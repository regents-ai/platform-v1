defmodule Regents.Keyfleet.Fleets.Changes.BuildInfluencerFleet do
  @moduledoc """
  Populates canonical machine id, slug, route path, public visibility, and
  normalized lowercase Base addresses for a verified on-chain Influencer Fleet
  (`KeyfleetInfluencer.sol`), then bootstraps its `general` project and rooms.
  """
  use Ash.Resource.Change

  alias Regents.Keyfleet.Fleets.Changes.BuildPersonalFleet
  alias Regents.Keyfleet.{Projects, Rooms}

  @default_code_repos 10
  @default_notebook_spaces 10
  @default_notebook_runs_per_day 100

  @impl true
  def change(changeset, _opts, _context) do
    name = Ash.Changeset.get_attribute(changeset, :name) || ""
    raw_slug = Ash.Changeset.get_argument(changeset, :slug)
    influencer_id = Ash.Changeset.get_attribute(changeset, :influencer_id)
    influencer_address = downcase_hex(Ash.Changeset.get_attribute(changeset, :influencer_address))

    factory_address =
      downcase_hex(Ash.Changeset.get_attribute(changeset, :influencer_factory_address))

    creator_address = downcase_hex(Ash.Changeset.get_attribute(changeset, :creator_address))

    slug = build_slug(raw_slug, name, influencer_id, influencer_address)
    id_suffix = String.replace(slug, "-", "_")

    id_prefix =
      if is_integer(influencer_id) and influencer_id > 0,
        do: "inf_#{influencer_id}_",
        else: "inf_"

    fleet_id = (id_prefix <> id_suffix) |> String.slice(0, 63) |> String.trim_trailing("_")

    changeset
    |> Ash.Changeset.force_change_attributes(%{
      id: fleet_id,
      slug: slug,
      path: "/keyfleet/influencer/#{slug}",
      kind: :influencer,
      preset: :influencer,
      visibility: :public,
      coming_soon: false,
      card_label: "INFLUENCER",
      type_number:
        if(is_integer(influencer_id) and influencer_id > 0, do: influencer_id, else: 1),
      sort_order: 60,
      influencer_address: influencer_address,
      influencer_factory_address: factory_address,
      creator_address: creator_address,
      trading_enabled: true,
      season_horizons: ["3h", "24h"],
      evidence_gate_required: false,
      max_code_repositories: @default_code_repos,
      max_notebook_spaces: @default_notebook_spaces,
      max_notebook_runs_per_day: @default_notebook_runs_per_day,
      code_provisioning_enabled: true,
      notebooks_provisioning_enabled: true
    })
    |> Ash.Changeset.after_action(fn _cs, fleet ->
      Projects.bootstrap_general!([fleet.id])
      Rooms.bootstrap_rooms!([fleet.id])
      {:ok, fleet}
    end)
  end

  defp build_slug(raw_slug, name, influencer_id, influencer_address) do
    explicit =
      case raw_slug do
        s when is_binary(s) and s != "" -> BuildPersonalFleet.normalize_slug(s, nil)
        _other -> ""
      end

    if explicit != "" do
      explicit
    else
      base = BuildPersonalFleet.normalize_slug(nil, name)
      suffix = slug_suffix(influencer_id, influencer_address)

      if base == "" do
        "influencer-#{suffix}"
      else
        String.slice(base, 0, 48) <> "-" <> suffix
      end
    end
  end

  defp slug_suffix(id, _addr) when is_integer(id) and id > 0, do: Integer.to_string(id)

  defp slug_suffix(_id, "0x" <> rest) when byte_size(rest) >= 8,
    do: String.slice(rest, 0, 8)

  defp slug_suffix(_id, _addr), do: "fleet"

  defp downcase_hex(value) when is_binary(value), do: value |> String.trim() |> String.downcase()
  defp downcase_hex(value), do: value
end
