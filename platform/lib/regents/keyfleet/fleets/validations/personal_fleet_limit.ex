defmodule Regents.Keyfleet.Fleets.Validations.PersonalFleetLimit do
  @moduledoc """
  Enforces the per-person active personal fleet ceiling (`max_personal_fleets/0`)
  when creating a private single-owner personal fleet.
  """
  use Ash.Resource.Validation

  require Ash.Query

  alias Regents.Account.Actors.{Human, System}

  @max_personal_fleets 3

  @doc "Maximum active (non-archived) personal fleets one human account may own."
  def max_personal_fleets, do: @max_personal_fleets

  @impl true
  def validate(_changeset, _opts, %{actor: %Human{human_account_id: account_id}}) do
    count =
      Regents.Keyfleet.Fleets.Fleet
      |> Ash.Query.for_read(:read, %{}, actor: %System{})
      |> Ash.Query.filter(
        kind == :personal and owner_human_account_id == ^account_id and is_nil(archived_at)
      )
      |> Ash.count!()

    if count < @max_personal_fleets do
      :ok
    else
      {:error,
       field: :name,
       message:
         "You already own #{@max_personal_fleets} active personal fleets. Archive one before creating another."}
    end
  end

  def validate(_changeset, _opts, _context) do
    {:error,
     field: :owner_human_account_id,
     message: "sign in with a human account to create a personal fleet"}
  end
end
