defmodule Regents.Techtree.Factory.Order.OpenPilot do
  @moduledoc false
  use Ash.Resource.Change

  alias Regents.Account.Accounts
  alias Regents.Account.Actors.{Admin, Human}
  alias Regents.Account.Actors.System, as: SystemActor
  alias Regents.Chain.Address

  @impl true
  def change(changeset, _, %{actor: %Admin{} = admin}) do
    owner_id =
      Ash.Changeset.get_argument(changeset, :human_account_id) || changeset.data.human_account_id

    selected = Ash.Changeset.get_argument(changeset, :payer_wallet)

    with {:ok, owner} <- owner(owner_id, selected, admin),
         wallets = Human.for_account(owner).wallet_addresses,
         {:ok, wallet} <-
           Address.normalize(selected || List.first(wallets)),
         true <- wallet in wallets do
      changeset
      |> Ash.Changeset.force_change_attribute(:human_account_id, owner.id)
      |> Ash.Changeset.force_change_attribute(
        :request_id,
        Ash.Changeset.get_argument(changeset, :request_id) || changeset.data.request_id
      )
      |> Ash.Changeset.force_change_attribute(:payer_wallet, wallet)
      |> Ash.Changeset.force_change_attribute(
        :project_name,
        changeset.data.project_name || "pilot-" <> Ecto.UUID.generate()
      )
    else
      _ ->
        Ash.Changeset.add_error(changeset,
          field: :human_account_id,
          message: "Select an existing customer with a linked paying wallet."
        )
    end
  end

  def change(changeset, _, _), do: changeset

  def owner(id, wallet, %Admin{} = admin) do
    with true <- Regents.pilot_founder?(admin),
         {:ok, [owner]} <- find_owner(id, wallet) do
      {:ok, owner}
    else
      _ -> :error
    end
  end

  def owner(_, _, _), do: :error

  defp find_owner(id, wallet) when id in [nil, ""] do
    with {:ok, normalized} <- Address.normalize(wallet),
         do: Accounts.accounts_holding_wallets([normalized], actor: %SystemActor{})
  end

  defp find_owner(id, _), do: Accounts.accounts_by_ids([id], actor: %SystemActor{})
end
