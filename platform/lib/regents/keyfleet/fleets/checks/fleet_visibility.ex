defmodule Regents.Keyfleet.Fleets.Checks.FleetVisibility do
  @moduledoc """
  Ash filter policy check enforcing private-fleet isolation:

    * `%System{}` sees every fleet.
    * `%Human{human_account_id: id}` sees public fleets plus their own personal fleets.
    * `%Agent{pairing: %Human{human_account_id: id}}` sees public fleets plus
      the personal fleets owned by the person they are paired with.
    * Everyone else (anonymous visitors, unpaired agents, other humans) sees
      ONLY `visibility == :public` fleets.
  """
  use Ash.Policy.FilterCheck

  import Ash.Expr

  alias Regents.Account.Actors.{Agent, Human, System}

  @impl true
  def describe(_opts), do: "fleet is public or owned by the actor (or their paired person)"

  @impl true
  def filter(%System{}, _authorizer, _opts), do: true

  def filter(%Human{human_account_id: id}, _authorizer, _opts) when is_integer(id),
    do: expr(visibility == :public or owner_human_account_id == ^id)

  def filter(%Agent{pairing: %Human{human_account_id: id}}, _authorizer, _opts)
      when is_integer(id),
      do: expr(visibility == :public or owner_human_account_id == ^id)

  def filter(_other, _authorizer, _opts), do: expr(visibility == :public)
end
