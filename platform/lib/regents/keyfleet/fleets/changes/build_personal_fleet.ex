defmodule Regents.Keyfleet.Fleets.Changes.BuildPersonalFleet do
  @moduledoc """
  Populates canonical machine id, slug, route path, private visibility, owner
  account id, and default code/notebook provisioning limits for a new private
  single-owner personal fleet, then bootstraps its `general` project in the
  same workflow.
  """
  use Ash.Resource.Change

  alias Regents.Account.Actors.Human
  alias Regents.Keyfleet.{Projects, Rooms}

  @default_code_repos 3
  @default_notebook_spaces 3
  @default_notebook_runs_per_day 25

  @doc "Default per-fleet quotas for a newly created personal fleet."
  def default_quotas do
    %{
      max_code_repositories: @default_code_repos,
      max_notebook_spaces: @default_notebook_spaces,
      max_notebook_runs_per_day: @default_notebook_runs_per_day
    }
  end

  @doc "Normalizes a user-supplied slug or derives one from a display name."
  @spec normalize_slug(String.t() | nil, String.t() | nil) :: String.t()
  def normalize_slug(slug, name) do
    raw =
      case slug do
        s when is_binary(s) and s != "" -> s
        _ -> name || ""
      end

    raw
    |> String.downcase()
    |> String.replace(~r/[^a-z0-9]+/, "-")
    |> String.trim("-")
    |> String.slice(0, 42)
  end

  @impl true
  def change(changeset, _opts, %{actor: %Human{human_account_id: account_id}}) do
    name = Ash.Changeset.get_attribute(changeset, :name)
    raw_slug = Ash.Changeset.get_argument(changeset, :slug)
    slug = normalize_slug(raw_slug, name)

    if slug == "" do
      Ash.Changeset.add_error(changeset,
        field: :name,
        message: "must contain at least one letter or digit"
      )
    else
      fleet_id = "pf_#{account_id}_" <> String.replace(slug, "-", "_")
      path = "/keyfleet/personal/#{account_id}-#{slug}"

      changeset
      |> Ash.Changeset.force_change_attributes(%{
        id: String.slice(fleet_id, 0, 63),
        slug: "#{account_id}-#{slug}",
        path: path,
        kind: :personal,
        preset: :personal,
        visibility: :private,
        coming_soon: false,
        card_label: "PERSONAL",
        type_number: 1,
        owner_human_account_id: account_id,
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
  end

  def change(changeset, _opts, _context) do
    Ash.Changeset.add_error(changeset,
      field: :owner_human_account_id,
      message: "human account required"
    )
  end
end
