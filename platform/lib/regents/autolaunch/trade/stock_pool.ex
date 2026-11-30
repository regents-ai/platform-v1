defmodule Regents.Autolaunch.Trade.StockPool do
  @moduledoc """
  Identifies Base stock/USDC pools by the deterministic address of Aerodrome's
  Slipstream V3 deployment. A matching address verifies the pool identity and
  spacing. Its depth and price still require a quote at a current block.

  Deployment source: https://github.com/aerodrome-finance/slipstream#deployment-addresses
  """

  alias RegentChain.Address

  @factory "0xf8f2eb4940cfe7d13603dddd87f123820fc061ef"
  @factory_bytes Address.decode(@factory) |> elem(1)
  @usdc "0x833589fcd6edb6e08f4c7c32d4f71b54bda02913"
  @usdc_bytes Address.decode(@usdc) |> elem(1)
  # EIP-1167 creation code containing the deployment's CLPool implementation.
  @init_hash ("3d602d80600a3d3981f3363d3d373d3d3d363d73" <>
                "c770898522d2a9c8da7a10d63989b6b58305b665" <> "5af43d82803e903d91602b57fd5bf3")
             |> Base.decode16!(case: :lower)
             |> ExKeccak.hash_256()

  @doc "Match dated positive-liquidity observations to the stock's supported pool addresses."
  def verified(%{"chain_id" => 8453, "decimals" => 8, "token_address" => token, "pools" => pools}) do
    for {:ok, stock} <- [Address.decode(token)],
        spacing <- [1, 10],
        expected = address(stock, spacing),
        pool <- pools,
        pool["kind"] == "contract" and pool["quote_address"] == @usdc,
        pool["identifier"] == expected,
        match?({amount, ""} when amount > 0, Float.parse(pool["liquidity_usd"] || "")),
        do:
          {expected,
           %{
             "tick_spacing" => spacing,
             "factory" => @factory,
             "venue" => "Aerodrome Slipstream V3"
           }}
  end

  def verified(_row), do: []

  defp address(stock, spacing) do
    [token0, token1] = Enum.sort([stock, @usdc_bytes])
    salt = ExKeccak.hash_256(<<0::96, token0::binary, 0::96, token1::binary, spacing::256>>)

    <<_::96, address::binary-size(20)>> =
      ExKeccak.hash_256(<<0xFF, @factory_bytes::binary, salt::binary, @init_hash::binary>>)

    Address.encode(address)
  end
end
