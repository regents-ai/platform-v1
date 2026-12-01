defmodule RegentsWeb.Capabilities do
  @moduledoc """
  What a paired agent may do on this site, in its person's words, which the
  Agents page shows. Each browser tool an agent signs for in
  `priv/tool_manifest.json` has its words here, or `nil` for a tool about the
  agent itself; the two are checked against each other when this module
  compiles, so a new signed tool cannot reach agents without saying what it lets
  them do.
  """

  path = Application.app_dir(:regents, "priv/tool_manifest.json")
  @external_resource path

  @words %{
    "regents_stake_position" => "Read your staking position",
    "regents_claims" => "Read your name claims",
    "regents_agent_whoami" => nil,
    "regents_agent_pair" => nil,
    "regents_return_brief" => "Read current Points, staking rewards and Keyfleet schedules",
    "regents_profile" => "Read your shared Regent profile",
    "regents_account_wallets" => "Read the wallets verified for your account",
    "regents_account_connections" => "Read your verified social connections",
    "regents_name_check" => "Check whether a .regent.eth name is available",
    "regents_name_allowance" => "Read how many free names your wallets can claim",
    "regents_name_claim_free" => "Reserve a name using one of your free claims",
    "regents_stake_prepare_steps" => "Prepare unsigned staking instructions for your wallet",
    "regents_redeem_summary" => "Read your Animata redemption position",
    "regents_redeem_prepare_steps" =>
      "Prepare unsigned Animata redemption instructions for your wallet",
    "regents_agent_status" => nil,
    "regents_account" => "Read your display name and ENS name",
    "regents_account_overview" =>
      "Read your account overview across Keyfleet, Autolaunch, Patchbay, and Techtree",
    "account_points" => "Read your Points",
    "messages_leave" => "Leave private messages for the Regents team"
  }

  signed =
    for %{"authentication" => "siwa_per_request", "name" => name} <-
          path |> File.read!() |> Jason.decode!() |> Map.fetch!("tools"),
        do: name

  unless MapSet.new(signed) == MapSet.new(Map.keys(@words)),
    do: raise("RegentsWeb.Capabilities must give words for every signed tool, and only those")

  @may signed |> Enum.map(&Map.fetch!(@words, &1)) |> Enum.reject(&is_nil/1) |> Enum.uniq()

  @doc "What a paired agent may do on this site, in its person's words, a line each."
  @spec may() :: [String.t()]
  def may, do: @may
end
