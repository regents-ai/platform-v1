defmodule Regents.Autolaunch.Trade.Answer do
  @moduledoc """
  Canonical JSON response shaping and refusal messages for Autolaunch Trade
  across HTTP API, WebMCP, hosted MCP, and CLI surfaces.
  """

  alias Regents.Autolaunch.Chain.Rpc
  alias Regents.Autolaunch.Trade.{Catalog, Quote, Steps}

  @refusals %{
    unknown_chain: {:unprocessable_entity, "Use chain base (8453) or robinhood (4663)."},
    unknown_asset:
      {:not_found,
       "That asset is not listed on this chain. Call autolaunch_trade_assets to inspect supported symbols and addresses."},
    same_asset: {:unprocessable_entity, "Sell and buy assets must be different."},
    invalid_amount:
      {:unprocessable_entity,
       "Send amount as a positive decimal string within the sell asset's decimals (for example \"100\" or \"0.25\")."},
    invalid_slippage:
      {:unprocessable_entity,
       "Send slippage_bps as a whole number between 1 and 1000 (default 50 = 0.50%)."},
    no_liquidity:
      {:unprocessable_entity, "No active pool quoted a positive output for that pair and size."},
    invalid_request:
      {:unprocessable_entity,
       "Send chain, sell, buy, and amount as text, plus optional slippage_bps (1..1000) and signer."},
    wrong_signer: {:forbidden, "That wallet is not one of this account's own wallets."},
    wallet_required: {:conflict, "This account has no wallet to act with."},
    authentication_required:
      {:unauthorized, "Sign in or call as a paired agent to prepare wallet steps."},
    chain_unavailable:
      {:service_unavailable, "The chain RPC could not be reached just now. Try again shortly."},
    invalid_chain_response:
      {:service_unavailable, "The chain RPC returned an unexpected answer. Try again shortly."},
    invalid_block_header:
      {:service_unavailable, "The chain RPC returned an unreadable block header."},
    wrong_chain:
      {:service_unavailable, "The configured RPC endpoint answered for another chain id."}
  }

  @doc "Formats supported chains and tradeable assets for `chain_filter`."
  @spec assets(term()) :: {:ok, map()} | {:error, atom()}
  def assets(chain_filter \\ "all") do
    with {:ok, filter} <- Catalog.normalize_filter(chain_filter) do
      chains = resolve_chains(filter)

      {:ok,
       %{
         chains: Enum.map(chains, &Catalog.chain_info/1),
         assets: chains |> Enum.flat_map(&Catalog.assets/1) |> Enum.map(&format_asset/1)
       }}
    end
  end

  defp resolve_chains(:all), do: Catalog.active_chains()
  defp resolve_chains(chain), do: Enum.filter(Catalog.active_chains(), &(&1 == chain))

  @doc "Runs a live multi-venue quote and formats the canonical payload."
  @spec quote(map()) :: {:ok, map()} | {:error, atom()}
  def quote(params) do
    with {:ok, quoted} <- Quote.quote(params) do
      {:ok, format_quote(quoted)}
    end
  end

  @doc "Prepares unsigned ERC-8021 trade steps for `signer` and formats the canonical payload."
  @spec prepare(map(), String.t()) :: {:ok, map()} | {:error, atom()}
  def prepare(params, signer) do
    with {:ok, prepared} <- Steps.prepare(params, signer) do
      {:ok, format_prepared(prepared)}
    end
  end

  @doc "Resolves `actor`'s wallet, prepares unsigned ERC-8021 steps, and formats the payload."
  @spec prepare_for_actor(map(), term()) :: {:ok, map()} | {:error, atom()}
  def prepare_for_actor(params, actor) do
    with {:ok, prepared} <- Steps.prepare_for_actor(params, actor) do
      {:ok, format_prepared(prepared)}
    end
  end

  @doc "HTTP status and human message for a Trade refusal atom."
  @spec refusal(atom()) :: {atom(), String.t()}
  def refusal(reason) when is_map_key(@refusals, reason), do: Map.fetch!(@refusals, reason)
  def refusal(_other), do: @refusals.chain_unavailable

  @doc "Formats a Quote.result into JSON-ready map."
  @spec format_quote(Quote.result()) :: map()
  def format_quote(quoted) do
    %{
      network: %{
        id: Atom.to_string(quoted.chain),
        chain_id: quoted.sell.chain_id,
        name: Catalog.chain_name(quoted.chain)
      },
      sell: %{
        symbol: quoted.sell.symbol,
        name: quoted.sell.name,
        address: quoted.sell.address,
        decimals: quoted.sell.decimals,
        amount_units: Integer.to_string(quoted.amount_in),
        amount: quoted.formatted_in
      },
      buy: %{
        symbol: quoted.buy.symbol,
        name: quoted.buy.name,
        address: quoted.buy.address,
        decimals: quoted.buy.decimals,
        amount_units: Integer.to_string(quoted.best.amount_out),
        amount: quoted.best.formatted_out,
        min_amount_units: Integer.to_string(quoted.min_amount_out),
        min_amount: quoted.formatted_min_out
      },
      slippage_bps: quoted.slippage_bps,
      execution_price: quoted.execution_price,
      inverse_price: quoted.inverse_price,
      best_route: format_venue(quoted.best),
      quotes: Enum.map(quoted.quotes, &format_venue/1),
      block: format_block(quoted.block)
    }
  end

  @doc "Formats a Steps.prepared into JSON-ready map."
  @spec format_prepared(Steps.prepared()) :: map()
  def format_prepared(prepared) do
    prepared.quote
    |> format_quote()
    |> Map.merge(%{
      signer: prepared.signer,
      approved: prepared.approved,
      blocked: format_blocked(prepared.blocked, prepared.quote),
      wallet: %{
        sell_balance_units: Integer.to_string(prepared.wallet_balance),
        sell_balance: Rpc.format_units(prepared.wallet_balance, prepared.quote.sell.decimals),
        allowance_units: Integer.to_string(prepared.allowance),
        allowance: Rpc.format_units(prepared.allowance, prepared.quote.sell.decimals)
      },
      chain: prepared.chain,
      steps: prepared.steps
    })
  end

  defp format_asset(asset) do
    %{
      chain: Atom.to_string(asset.chain),
      chain_id: asset.chain_id,
      symbol: asset.symbol,
      name: asset.name,
      address: asset.address,
      decimals: asset.decimals,
      category: asset.category
    }
  end

  defp format_venue(venue) do
    base = %{
      venue_id: venue.venue_id,
      protocol: venue.protocol,
      label: venue.label,
      router: venue.router,
      amount_out_units: Integer.to_string(venue.amount_out),
      amount_out: venue.formatted_out,
      bps_vs_best: venue.bps_vs_best,
      gas_estimate: venue.gas_estimate
    }

    if venue.kind == :robinhood_two_hop do
      Map.put(base, :intermediate, %{
        symbol: "USDG",
        amount: venue.params.formatted_usdg_out
      })
    else
      base
    end
  end

  defp format_blocked(nil, _quoted), do: nil

  defp format_blocked(:not_enough_balance, quoted) do
    %{
      code: "not_enough_balance",
      message:
        "This wallet holds less #{quoted.sell.symbol} on #{Catalog.chain_name(quoted.chain)} than this swap requires."
    }
  end

  defp format_block(block) do
    %{
      number: block.number,
      hash: block.hash,
      timestamp: block.timestamp,
      read_at: block.timestamp |> DateTime.from_unix!() |> DateTime.to_iso8601()
    }
  end
end
