defmodule Regents.A2A.Checks.TaskOwner do
  @moduledoc """
  Ash policy check verifying that the calling A2A actor owns the task being
  created or canceled (`owner_key == actor.a2a_owner_key`).
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the caller owns the A2A task"

  @impl true
  def match?(
        %{a2a_owner_key: owner_key},
        %{changeset: %Ash.Changeset{} = changeset},
        _opts
      )
      when is_binary(owner_key) and owner_key != "" do
    Ash.Changeset.get_attribute(changeset, :owner_key) == owner_key
  end

  def match?(_actor, _context, _opts), do: false
end
