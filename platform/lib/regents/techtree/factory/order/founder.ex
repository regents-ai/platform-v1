defmodule Regents.Techtree.Factory.Order.Founder do
  @moduledoc false
  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_), do: "the configured pilot founder"
  @impl true
  def match?(%Regents.Account.Actors.Admin{} = admin, _, _), do: Regents.pilot_founder?(admin)
  def match?(_, _, _), do: false
end
