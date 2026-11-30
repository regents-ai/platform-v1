defmodule Regents.Autolaunch.Earn do
  @moduledoc """
  Earn: a person or agent lends USDC on Base through a market such as Aave V3,
  sees its balance grow, and takes it back, all from Regents.Autolaunch. The site only
  prepares the wallet steps; the wallet's own key signs and sends them, and
  the market's contracts hold the funds. The products are plain data
  (`Regents.Autolaunch.Earn.Catalog`); every figure is read from the chain at the
  latest block (`Regents.Autolaunch.Earn.Chain`), and nothing is stored. See
  `platform/docs/earn-design.md`.
  """

  use Ash.Domain, otp_app: :regents, extensions: [AshAi]

  @doc """
  The refusal an operation answered with, as the atom its surfaces turn into
  words: the reason it named (`Regents.Autolaunch.Earn.Refused`), or `:invalid_request`
  for input the action itself does not take.

  Those are the only two that reach it. Every operation names its refusal as
  an atom and raises nothing it keeps. A policy never refuses where this is
  asked: the page reads the terms, which anyone may, and its panel always
  calls as a person; the HTTP routes are not there while Earn is off
  (`RegentsWeb.Autolaunch.Router.admit_earn/2`), every caller of the private ones is
  the actor its policy admits (the person on their own route, a paired agent
  on the agent routes), and the steps route is refused before the router in
  prelaunch read-only mode (`RegentsWeb.Autolaunch.Prelaunch`), both set when the site
  starts; the hosted MCP tools put their own errors into words.
  """
  def reason(%Ash.Error.Unknown{errors: [%Regents.Autolaunch.Earn.Refused{reason: reason}]}),
    do: reason

  def reason(%Ash.Error.Forbidden{}), do: :earn_unavailable

  def reason(%Ash.Error.Invalid{}), do: :invalid_request

  # The hosted MCP tools: the four operations every agent surface runs, each with
  # its browser tool's title, listed and run only as their policies allow (only
  # while the site offers Earn, and never by a connected app calling as itself).
  tools do
    tool :earn_products, Regents.Autolaunch.Earn.Product, :products_answer do
      title("Compare live DeFi yield vaults on Base and Robinhood Chain")

      description "List and rank every yield vault Autolaunch aggregates across Base (Aave V3 USDC/WETH/EURC/cbBTC, Morpho ERC-4626 Gauntlet/Steakhouse/Clearstar/Moonwell vaults, Spark Savings sUSDC, Compound III Comet USDC) and Robinhood Chain (Morpho ERC-4626 Steakhouse/Yearn/Galaxy USDG vaults), sorted highest APY first. Each vault is read live onchain (shared for up to ten seconds): id, chain_id, chain_name, protocol, kind (aave_v3, erc4626, compound_v3), market, asset, decimals, exact pool/asset/market_token addresses, rate_now (yearly_percent and ray in 10^27), supplied, available liquidity, supply_cap, capacity, status, block, and risks. Every amount is in the asset's smallest units. Reads only."

      annotations(
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: true
      )
    end

    tool :earn_quote, Regents.Autolaunch.Earn.Product, :quote_answer do
      title("Preview an Earn deposit or withdrawal")

      description "Preview a deposit or withdrawal on any Base or Robinhood Chain Earn vault (Aave V3, Morpho ERC-4626, Spark, or Compound III) for one of my person's own wallets, at the latest block, without its wallet calls: amount moved, whether the wallet's token approval already covers a deposit, any onchain blocker (market_inactive, market_paused, market_frozen, not_enough_usdc, over_supply_cap, over_balance, or not_available_now), wallet balance, asset_balance, allowance, and block. Changes nothing."

      annotations(
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: true
      )
    end

    tool :earn_positions, Regents.Autolaunch.Earn.Product, :positions_answer do
      title("Read my Earn balances across Base and Robinhood Chain")

      description "Read my person's live position in every aggregated Base and Robinhood Chain Earn vault (Aave V3, Morpho, Spark, Compound III) for the signed-in wallet at the latest block: balance with accrued interest (position none or held), wallet asset_balance, allowance, and block. Every amount is in the asset's smallest units. Changes nothing."

      annotations(
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: true
      )
    end

    tool :prepare_earn, Regents.Autolaunch.Earn.Product, :prepare_answer do
      title("Prepare non-custodial Earn deposit or withdrawal steps")

      description "Prepare unsigned non-custodial wallet steps (with Regents' ERC-8021 Builder Code appended) for a deposit or withdrawal on any Base or Robinhood Chain Earn vault (Aave V3 supply/withdraw, ERC-4626 deposit/withdraw/redeem for Morpho & Spark, or Compound III Comet supply/withdraw). Deposits return an exact ERC-20 approval step (usdc_approval or asset_approval) plus supply; withdrawals return withdraw (using everything: true to redeem/withdraw the entire balance including accrued interest). The site never holds funds; the wallet's own key signs and sends each step. Changes nothing."

      annotations(
        read_only_hint: true,
        destructive_hint: false,
        idempotent_hint: true,
        open_world_hint: true
      )
    end
  end

  # The four operations every agent surface runs, by the names the hosted MCP
  # tools carry, then the readings the page draws from.
  resources do
    resource Regents.Autolaunch.Earn.Product do
      define :earn_products, action: :products_answer
      define :earn_quote, action: :quote_answer, args: [:product, :kind]
      define :earn_positions, action: :positions_answer
      define :prepare_earn, action: :prepare_answer, args: [:product, :kind]
      define :read_earn_terms, action: :terms, args: [:product]
      define :read_earn_position, action: :position, args: [:product]
      define :prepare_earn_steps, action: :prepare, args: [:product, :kind]
    end
  end
end
