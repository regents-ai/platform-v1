defmodule RegentsWeb.AgentTools.Portfolio do
  @moduledoc "Account reads, free name reservations and unsigned Base wallet instructions."

  alias Regents.Account.{Accounts, Names}
  alias Regents.Account.Actors.Agent
  alias Regents.{Redeem, Stake}
  alias RegentsWeb.AgentTools.Public.Refused
  alias RegentsWeb.Chain.ReadBudget

  @uint256_limit 2 ** 256

  def profile(%Agent{} = actor) do
    case RegentsWeb.Account.ProfileOwner.identity(actor) do
      nil -> Refused.unavailable()
      owner -> read_profile(owner)
    end
  end

  defp read_profile(owner) do
    case RegentIdentity.get_my_profile(actor: owner) do
      {:ok, nil} ->
        Refused.error(
          404,
          "profile_not_created",
          "Your profile has not been created.",
          "Sign in once to create your profile."
        )

      {:ok, profile} ->
        {:ok, %{profile: RegentIdentity.present(profile)}}

      {:error, reason} ->
        Refused.from_domain(reason)
    end
  end

  def wallets(actor),
    do: {:ok, %{wallets: actor.wallet_addresses, primary: actor.beneficiary_wallet_address}}

  def connections(%Agent{} = actor) do
    case Accounts.list_my_linked_identities(actor: actor) do
      {:ok, links} ->
        {:ok,
         %{
           connections:
             Enum.map(links, &Map.take(&1, [:provider, :username, :display_name, :verified_at]))
         }}

      {:error, reason} ->
        Refused.from_domain(reason)
    end
  end

  def name_check(label, %Agent{} = actor) do
    with [] <- Names.label_problems(label),
         {:ok, claimed} <- Names.label_claimed?(label, actor: actor) do
      {:ok, %{label: label, available: !claimed, problems: []}}
    else
      [problem | _] -> invalid_label(problem)
      {:error, reason} -> Refused.from_domain(reason)
    end
  end

  def name_allowance(%Agent{} = actor) do
    case Names.list_my_allowances(actor: actor) do
      {:ok, allowances} ->
        {:ok, %{free: Enum.sum_by(allowances, &max(&1.snapshot_total - &1.free_mints_used, 0))}}

      {:error, reason} ->
        Refused.from_domain(reason)
    end
  end

  def claim_name(label, %Agent{} = actor) do
    with false <- Regents.read_only?(),
         :ok <- Regents.Limits.admit(:regents_name_claim_free, actor.privy_user_id),
         {:ok, claim} <- Names.claim_free_name(label, actor: actor) do
      RegentsWeb.VisitLog.step("name_claimed")
      {:ok, %{claim: Names.present(claim)}}
    else
      true -> Refused.error(403, "read_only", "Name claims are paused.", "Use the writable site.")
      {:limited, seconds} -> rate_limited(seconds)
      {:error, reason} -> Refused.from_domain(reason)
    end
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
         {:ok, summary} <- Redeem.account_for_wallet(wallet, nil, nil) do
      {:ok, %{summary: summary}}
    else
      {:error, reason} -> Refused.from_domain(reason)
    end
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

  defp signer(_actor),
    do:
      Refused.error(
        409,
        "wallet_required",
        "This account has no verified wallet.",
        "Link a wallet to the paired account."
      )

  defp admit(key) do
    case ReadBudget.admit(key) do
      :ok -> :ok
      {:limited, seconds} -> rate_limited(seconds)
    end
  end

  defp rate_limited(seconds),
    do:
      Refused.error(429, "rate_limited", "Too many requests.", "Try again in #{seconds} seconds.")

  defp invalid_label(problem),
    do: Refused.error(422, "invalid_label", "This label cannot be claimed.", problem)

  defp error(code, message), do: Refused.error(422, code, message, message)
end
