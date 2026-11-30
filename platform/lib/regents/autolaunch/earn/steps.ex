defmodule Regents.Autolaunch.Earn.Steps do
  @moduledoc """
  Non-custodial wallet steps for multi-protocol Earn deposits and withdrawals
  across Aave V3, ERC-4626 vaults (Morpho / Spark on Base & Robinhood Chain),
  and Compound III Comet, built at the latest block with Regents' ERC-8021
  Builder Code appended to every step (`RegentChain.Review.step/3`).
  """

  alias RegentChain.{Call, Review}
  alias Regents.Autolaunch.Chain.{Abi, Client}
  alias Regents.Autolaunch.Earn.{Catalog, Chain, States}

  @type prepared :: %{
          kind: States.kind(),
          product: Catalog.product(),
          chain: map(),
          terms: Chain.terms(),
          holding: Chain.holding(),
          withdrawal: States.withdrawal() | nil,
          units: non_neg_integer(),
          approved: boolean(),
          blocked: States.reason() | nil,
          steps: [map()]
        }

  @doc """
  What `request` (`product`, `kind`, and `amount` in the asset's smallest units
  or, for a withdrawal, `everything: true`) comes to for `signer` at the latest
  block, with its wallet steps.
  """
  @spec prepare(map(), String.t()) :: {:ok, prepared()} | {:error, atom()}
  def prepare(%{product: id, kind: kind} = request, signer) do
    with {:ok, product} <- Catalog.product(id),
         {:ok, asked} <- asked(kind, request),
         {:ok, lab} <- Catalog.lab(product),
         {:ok, terms, holding} <- Chain.read(product, lab, signer) do
      {:ok,
       kind
       |> built(asked, product, terms, holding)
       |> Map.merge(%{kind: kind, product: product, chain: Client.chain(lab), terms: terms})
       |> Map.put(:holding, holding)}
    end
  end

  defp asked(:deposit, %{amount: units} = request) when is_integer(units) and units > 0,
    do: if(request[:everything] == true, do: {:error, :invalid_amount}, else: {:ok, units})

  defp asked(:withdraw, %{everything: true} = request),
    do:
      if(is_nil(request[:amount]),
        do: {:ok, States.withdrawal(:everything)},
        else: {:error, :invalid_amount}
      )

  defp asked(:withdraw, %{amount: units}) when is_integer(units) and units > 0,
    do: {:ok, States.withdrawal(units)}

  defp asked(_kind, _request), do: {:error, :invalid_amount}

  defp built(:deposit, units, product, terms, holding) do
    blocked =
      States.blocked(%{
        kind: :deposit,
        status: terms.status,
        units: units,
        funds: holding.usdc,
        capacity: terms.capacity
      })

    %{
      withdrawal: nil,
      units: units,
      approved: States.readiness(units, holding.allowance) == :approved,
      blocked: reason(blocked),
      steps: deposit_steps(Catalog.kind(product), product, units, holding.wallet)
    }
  end

  defp built(:withdraw, withdrawal, product, terms, holding) do
    blocked =
      States.blocked(%{
        kind: :withdraw,
        status: terms.status,
        position: holding.position,
        withdrawal: withdrawal,
        liquidity: terms.available
      })

    %{
      withdrawal: withdrawal,
      units: States.withdrawn(withdrawal, holding.balance),
      approved: true,
      blocked: reason(blocked),
      steps: withdraw_steps(Catalog.kind(product), product, withdrawal, holding)
    }
  end

  defp approval_step(product, units) do
    step_name = if product.asset == "USDC", do: "usdc_approval", else: "asset_approval"

    Review.step(
      step_name,
      product.asset_address,
      Abi.encode_erc20("approve", [product.pool, units])
    )
  end

  defp deposit_steps(:aave_v3, product, units, wallet) do
    [
      approval_step(product, units),
      Review.step(
        "supply",
        product.pool,
        Call.encode("supply(address,uint256,address,uint16)", [
          product.asset_address,
          units,
          wallet,
          0
        ])
      )
    ]
  end

  defp deposit_steps(:erc4626, product, units, wallet) do
    [
      approval_step(product, units),
      Review.step(
        "supply",
        product.pool,
        Call.encode("deposit(uint256,address)", [units, wallet])
      )
    ]
  end

  defp deposit_steps(:compound_v3, product, units, _wallet) do
    [
      approval_step(product, units),
      Review.step(
        "supply",
        product.pool,
        Call.encode("supply(address,uint256)", [product.asset_address, units])
      )
    ]
  end

  defp withdraw_steps(:aave_v3, product, withdrawal, holding) do
    [
      Review.step(
        "withdraw",
        product.pool,
        Call.encode("withdraw(address,uint256,address)", [
          product.asset_address,
          States.withdraw_units(withdrawal),
          holding.wallet
        ])
      )
    ]
  end

  defp withdraw_steps(:erc4626, product, :everything, holding) do
    shares = Map.get(holding, :shares, 0)

    [
      Review.step(
        "withdraw",
        product.pool,
        Call.encode("redeem(uint256,address,address)", [shares, holding.wallet, holding.wallet])
      )
    ]
  end

  defp withdraw_steps(:erc4626, product, {:amount, units}, holding) do
    [
      Review.step(
        "withdraw",
        product.pool,
        Call.encode("withdraw(uint256,address,address)", [units, holding.wallet, holding.wallet])
      )
    ]
  end

  defp withdraw_steps(:compound_v3, product, withdrawal, _holding) do
    [
      Review.step(
        "withdraw",
        product.pool,
        Call.encode("withdraw(address,uint256)", [
          product.asset_address,
          States.withdraw_units(withdrawal)
        ])
      )
    ]
  end

  defp reason(:ok), do: nil
  defp reason({:blocked, reason}), do: reason
end
