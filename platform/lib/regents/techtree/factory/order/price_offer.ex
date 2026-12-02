defmodule Regents.Techtree.Factory.Order.PriceOffer do
  @moduledoc false
  use Ash.Resource.Change
  alias Regents.Techtree.Factory.Offer

  @impl true
  def change(changeset, _, _) do
    lane = Ash.Changeset.get_argument(changeset, :lane) || changeset.data.lane
    tier = Ash.Changeset.get_argument(changeset, :model_tier)
    fee = Ash.Changeset.get_argument(changeset, :diagnostic_fee_cents)

    case Offer.snapshot(lane, tier, fee) do
      {:ok, quote} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:lane, lane)
        |> Ash.Changeset.force_change_attribute(:offer, quote.offer)
        |> Ash.Changeset.force_change_attribute(:model_tier, tier)
        |> Ash.Changeset.force_change_attribute(:accepted_max_cents, quote.price_cents)
        |> Ash.Changeset.force_change_attribute(:cogs_limit_cents, quote.cogs_max_cents)
        |> Ash.Changeset.force_change_attribute(:diagnostic_fee_cents, quote.diagnostic_fee_cents)
        |> Ash.Changeset.force_change_attribute(:commercial_terms, quote.terms)

      {:error, message} ->
        Ash.Changeset.add_error(changeset, field: :offer, message: message)
    end
  end
end
