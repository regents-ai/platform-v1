defmodule Regents.Autolaunch.Trade.Steps do
  @moduledoc """
  Non-custodial unsigned transaction step builder for Autolaunch Trade swaps on
  Base (Uniswap V3 SwapRouter02, Aerodrome Slipstream, Aerodrome V2) and
  Robinhood Chain (1-hop `USDG <-> STOCK` and 2-hop `STOCK_A -> USDG -> STOCK_B`
  rotations), with Regents' ERC-8021 Builder Code appended to every step.
  """

  alias RegentChain.{Call, Review}
  alias Regents.Autolaunch.Chain.{Abi, Client, Multicall, Rpc}
  alias Regents.Autolaunch.CoveredCalls.Signer
  alias Regents.Autolaunch.Trade.Quote

  @deadline_seconds 600

  @type prepared :: %{
          quote: Quote.result(),
          signer: String.t(),
          chain: map(),
          wallet_balance: non_neg_integer(),
          allowance: non_neg_integer(),
          approved: boolean(),
          blocked: :not_enough_balance | nil,
          steps: [map()]
        }

  @doc """
  Resolves the acting account's verified wallet (or named linked `signer`) and
  builds unsigned ERC-8021 calldata steps for `request`.
  """
  @spec prepare_for_actor(map(), term()) :: {:ok, prepared()} | {:error, atom()}
  def prepare_for_actor(request, actor) when is_map(request) do
    with {:ok, signer} <- Signer.step_wallet(actor, request[:signer]) do
      prepare(Map.delete(request, :signer), signer)
    end
  end

  @doc """
  Quotes the best live venue for `request`, inspects `signer`'s balance and
  allowance at the exact same block, and builds unsigned ERC-8021 calldata steps.
  """
  @spec prepare(map(), String.t()) :: {:ok, prepared()} | {:error, atom()}
  def prepare(request, signer) when is_map(request) and is_binary(signer) do
    with {:ok, quoted} <- Quote.quote(request),
         {:ok, wallet_balance, allowance} <- read_wallet(quoted, signer) do
      approved = allowance >= quoted.amount_in
      blocked = if wallet_balance < quoted.amount_in, do: :not_enough_balance, else: nil

      {:ok,
       %{
         quote: quoted,
         signer: signer,
         chain: Client.chain(quoted.lab),
         wallet_balance: wallet_balance,
         allowance: allowance,
         approved: approved,
         blocked: blocked,
         steps: build_steps(quoted, signer)
       }}
    end
  end

  defp read_wallet(quoted, signer) do
    reads = [
      {quoted.sell.address, Call.encode("balanceOf(address)", [signer])},
      {quoted.sell.address,
       Call.encode("allowance(address,address)", [signer, quoted.best.router])}
    ]

    with {:ok, [bal_raw, allow_raw]} <- Multicall.read(reads, quoted.block, quoted.rpc_opts),
         {:ok, balance} <- decode_uint(bal_raw),
         {:ok, allowance} <- decode_uint(allow_raw) do
      {:ok, balance, allowance}
    end
  end

  defp decode_uint(<<value::256>>), do: {:ok, value}
  defp decode_uint(:reverted), do: {:error, :chain_unavailable}
  defp decode_uint(_other), do: {:error, :invalid_chain_response}

  defp build_steps(%{best: %{kind: :uniswap_v3} = best} = quoted, signer) do
    swap_data =
      Call.encode("exactInputSingle((address,address,uint24,address,uint256,uint256,uint160))", [
        {
          quoted.sell.address,
          quoted.buy.address,
          best.params.fee,
          signer,
          quoted.amount_in,
          quoted.min_amount_out,
          0
        }
      ])

    [
      approval_step("token_approval", quoted.sell.address, best.router, quoted.amount_in),
      Review.step("swap", best.router, swap_data)
    ]
  end

  defp build_steps(%{best: %{kind: :aerodrome_cl} = best} = quoted, signer) do
    deadline = quoted.block.timestamp + @deadline_seconds

    swap_data =
      Call.encode(
        "exactInputSingle((address,address,int24,address,uint256,uint256,uint256,uint160))",
        [
          {
            quoted.sell.address,
            quoted.buy.address,
            best.params.tick_spacing,
            signer,
            deadline,
            quoted.amount_in,
            quoted.min_amount_out,
            0
          }
        ]
      )

    [
      approval_step("token_approval", quoted.sell.address, best.router, quoted.amount_in),
      Review.step("swap", best.router, swap_data)
    ]
  end

  defp build_steps(%{best: %{kind: :aerodrome_v2} = best} = quoted, signer) do
    deadline = quoted.block.timestamp + @deadline_seconds

    route = [
      {quoted.sell.address, quoted.buy.address, best.params.stable, best.params.factory}
    ]

    swap_data =
      Call.encode(
        "swapExactTokensForTokens(uint256,uint256,(address,address,bool,address)[],address,uint256)",
        [quoted.amount_in, quoted.min_amount_out, route, signer, deadline]
      )

    [
      approval_step("token_approval", quoted.sell.address, best.router, quoted.amount_in),
      Review.step("swap", best.router, swap_data)
    ]
  end

  defp build_steps(%{best: %{kind: :robinhood_direct} = best} = quoted, signer) do
    swap_data =
      Call.encode("swapExactIn(address,address,uint256,uint256,address)", [
        quoted.sell.address,
        quoted.buy.address,
        quoted.amount_in,
        quoted.min_amount_out,
        signer
      ])

    [
      approval_step("token_approval", quoted.sell.address, best.router, quoted.amount_in),
      Review.step("swap", best.router, swap_data)
    ]
  end

  defp build_steps(%{best: %{kind: :robinhood_two_hop, params: p}} = quoted, signer) do
    half_slip = max(div(quoted.slippage_bps, 2), 1)
    min_usdg = div(p.usdg_out * (10_000 - half_slip), 10_000)

    hop1_data =
      Call.encode("swapExactIn(address,address,uint256,uint256,address)", [
        quoted.sell.address,
        p.usdg_address,
        quoted.amount_in,
        min_usdg,
        signer
      ])

    hop2_data =
      Call.encode("swapExactIn(address,address,uint256,uint256,address)", [
        p.usdg_address,
        quoted.buy.address,
        min_usdg,
        quoted.min_amount_out,
        signer
      ])

    [
      approval_step("token_approval", quoted.sell.address, p.hop1_route, quoted.amount_in),
      Review.step("swap_hop_1", p.hop1_route, hop1_data),
      approval_step("usdg_approval", p.usdg_address, p.hop2_route, min_usdg),
      Review.step("swap_hop_2", p.hop2_route, hop2_data)
    ]
  end

  defp approval_step(name, token, spender, amount) do
    Review.step(name, token, Abi.encode_erc20("approve", [spender, amount]))
  end

  @doc "Formats `wallet_balance` in human units for `prepared`'s sell asset."
  @spec formatted_balance(prepared()) :: String.t()
  def formatted_balance(%{wallet_balance: balance, quote: %{sell: sell}}),
    do: Rpc.format_units(balance, sell.decimals)
end
