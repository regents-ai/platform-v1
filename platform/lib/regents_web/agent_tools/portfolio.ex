defmodule RegentsWeb.AgentTools.Portfolio do
  @moduledoc "Account reads, free name reservations and unsigned Base wallet instructions."

  alias Regents.Account.{Accounts, Names}
  alias Regents.Account.Actors.Agent
  alias Regents.{Redeem, Stake}
  alias RegentsWeb.AgentTools.Public.Refused
  alias RegentsWeb.Chain.ReadBudget

  @uint256_limit 2 ** 256

  def profile(actor) do
    owner = %RegentIdentity.Owner{
      app_id: Application.fetch_env!(:regents, :privy)[:app_id],
      privy_user_id: actor.privy_user_id
    }

    case RegentIdentity.get_my_profile(actor: owner) do
      {:ok, nil} -> error("profile_not_created", "Sign in once to create your profile.")
      {:ok, profile} -> {:ok, %{profile: RegentIdentity.present(profile)}}
      {:error, reason} -> {:error, reason}
    end
  end

  def wallets(actor),
    do: {:ok, %{wallets: actor.wallet_addresses, primary: actor.beneficiary_wallet_address}}

  def connections(%Agent{pairing: human}) do
    with {:ok, links} <- Accounts.list_my_linked_identities(actor: human) do
      {:ok,
       %{
         connections:
           Enum.map(links, &Map.take(&1, [:provider, :username, :display_name, :verified_at]))
       }}
    end
  end

  def name_check(label, %Agent{pairing: human}) do
    case Names.label_problems(label) do
      [] ->
        with {:ok, claimed} <- Names.label_claimed?(label, actor: human),
             do: {:ok, %{label: label, available: !claimed, problems: []}}

      problems ->
        {:ok, %{label: label, available: false, problems: problems}}
    end
  end

  def name_allowance(%Agent{pairing: human}) do
    with {:ok, allowances} <- Names.list_my_allowances(actor: human) do
      {:ok, %{free: Enum.sum_by(allowances, &max(&1.snapshot_total - &1.free_mints_used, 0))}}
    end
  end

  def claim_name(label, %Agent{} = agent) do
    with false <- Regents.read_only?(),
         {:ok, claim} <- Regents.Repo.transact(fn -> reserve_name(label, agent) end) do
      RegentsWeb.VisitLog.step("name_claimed")
      {:ok, claim}
    else
      true -> error("read_only", "Name claims are paused.")
      refusal -> refusal
    end
  end

  defp reserve_name(label, %Agent{pairing: human} = agent) do
    with :ok <- Agent.lock_pairing(agent),
         {:ok, claim} <- Names.claim_free_name(label, actor: human),
         do: {:ok, %{claim: Names.present(claim)}}
  end

  def stake_steps(%{action: action} = args, actor) do
    with {:ok, wallet} <- signer(actor),
         :ok <- valid_amount(action, args[:amount]) do
      form = %{action: action, amount: args[:amount], for_other: false}
      steps = Stake.Steps.steps(wallet, nil, form)

      review =
        Enum.filter(steps, &(&1.step == action or (action == "stake" and &1.step == "approve")))

      {:ok, %{chain_id: 8453, signer: wallet, steps: review}}
    end
  end

  defp valid_amount(action, amount) when action in ["stake", "unstake"] do
    case Stake.parse_amount(amount) do
      {:ok, raw} when raw > 0 and raw < @uint256_limit -> :ok
      _ -> error("invalid_amount", "Use a positive REGENT amount with up to 18 decimal places.")
    end
  end

  defp valid_amount(_claim, nil), do: :ok
  defp valid_amount(_claim, _amount), do: error("invalid_amount", "A claim takes no amount.")

  def redeem_summary(%{actor: actor, source_context: context}) do
    with {:ok, wallet} <- signer(actor),
         :ok <- admit(context[:patchbay_limit_key] || actor.wallet_address),
         {:ok, summary} <- Redeem.account_for_wallet(wallet, nil, nil),
         do: {:ok, %{summary: summary}}
  end

  def redeem_steps(%{collection: collection, token_id: id}, actor) do
    with {:ok, wallet} <- signer(actor), {:ok, _} <- Redeem.Steps.token_id(id) do
      {:ok,
       %{
         chain_id: 8453,
         signer: wallet,
         steps: Redeem.Steps.steps(%{collection: collection, token_id: id})
       }}
    else
      :error -> error("invalid_token_id", "Use a token ID from 1 to 999.")
      error -> error
    end
  end

  defp signer(%{beneficiary_wallet_address: wallet}) when is_binary(wallet), do: {:ok, wallet}
  defp signer(_actor), do: error("wallet_required", "Link a wallet to the paired account.")

  defp admit(key) do
    case ReadBudget.admit(key) do
      :ok -> :ok
      {:limited, seconds} -> error("rate_limited", "Try again in #{seconds} seconds.")
    end
  end

  defp error(code, message),
    do:
      {:error, Refused.exception(body: %{error: %{code: code, message: message, hint: message}})}
end
