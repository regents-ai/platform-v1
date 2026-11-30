defmodule Regents.Keyfleet.PersonalFleetAccessTest do
  use ExUnit.Case, async: false

  alias Regents.Account.Actors.Human
  alias Regents.Keyfleet.{Access, Fleets, Keys, Rooms}
  alias Regents.Keyfleet.Graph.Checks.KeyActor
  alias RegentsWeb.Keyfleet.RouteCatalog
  alias RegentsWeb.NotFoundError

  test "a newly created personal workspace belongs only to its owner, until archived" do
    owner = %Human{human_account_id: System.unique_integer([:positive])}
    outsider = %Human{human_account_id: owner.human_account_id + 1}
    route = "/keyfleet/personal/:slug/projects/:project"

    assert {:error, :checked} =
             Regents.Repo.transaction(fn ->
               fleet = Fleets.create_personal_fleet!(%{name: "Private lab"}, actor: owner)
               params = %{"slug" => fleet.slug, "project" => "general"}

               assert RouteCatalog.fetch!(route, params, owner).fleet_id == fleet.id
               assert Access.member?(owner, fleet.id)
               assert %{token_id: 1} = Keys.identity(owner, fleet.id)
               assert [%{token_id: 1, ownership_epoch: 1}] = Keys.held_keys(owner, fleet.id)
               assert %{slug: "general"} = Rooms.get_room!(fleet.id, "general", actor: owner)

               assert {:ok, %{auth: %{chain_block: nil, key: %{token_id: 1}}}} =
                        KeyActor.command(owner, fleet.id, 1, "new-task", 5_000)

               for visitor <- [nil, outsider] do
                 assert_raise NotFoundError, fn -> RouteCatalog.fetch!(route, params, visitor) end
                 refute Access.allowed?(visitor, :read, :people_room, fleet.id)
                 assert [] = Keys.held_keys(visitor, fleet.id)
                 assert {:error, %Ash.Error.Forbidden{}} =
                          Rooms.list_rooms(fleet.id, actor: visitor)

                 assert {:error, %Regents.Keyfleet.Graph.Errors.NotKeyHolderError{}} =
                          KeyActor.command(visitor, fleet.id, 1, "new-task", 5_000)
               end

               Fleets.archive_personal_fleet!(fleet, actor: owner)
               assert_raise NotFoundError, fn -> RouteCatalog.fetch!(route, params, owner) end
               refute Access.member?(owner, fleet.id)
               Regents.Repo.rollback(:checked)
             end)
  end
end
