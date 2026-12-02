defmodule Regents.Techtree.Factory.Order.PrepareRequest do
  @moduledoc """
  Populates requester identity (`human_account_id`, `agent_wallet`), derives a
  safe lowercase-hyphenated `project_name` slug when omitted, and validates any
  uploaded base64 material archive (`<= 5 MiB` `.tar.gz`) before persisting a
  new Factory order.
  """

  use Ash.Resource.Change

  alias Regents.Chain.Address
  alias Regents.Techtree.Factory.{Order, PilotInvoice}
  alias Regents.Techtree.Projects.Package

  @slug_max 63
  # 5 MiB raw archive expands to at most 4 * ceil(5 MiB / 3) base64 characters.
  @max_intake_base64 4 * div(5_242_880 + 2, 3) + 64

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> set_requester(context.actor)
    |> attach_materials()
    |> accept_offer(context.actor)
    |> ensure_project_name()
  end

  defp accept_offer(changeset, actor) do
    offer = Ash.Changeset.get_argument(changeset, :offer)
    cap = Ash.Changeset.get_argument(changeset, :accepted_max_cents)
    request_id = Ash.Changeset.get_argument(changeset, :request_id)
    selected = Ash.Changeset.get_argument(changeset, :payer_wallet)

    cond do
      Enum.all?([offer, cap, request_id, selected], &is_nil/1) ->
        changeset

      offer != Order.pilot_offer() or cap != Order.pilot_cents() ->
        invalid(changeset, :offer, "Accept the prepaid $149 Skills pilot and its refund terms.")

      is_nil(request_id) ->
        invalid(
          changeset,
          :request_id,
          "Use a new request UUID per order, and keep it on retries."
        )

      Ash.Changeset.get_attribute(changeset, :lane) != :skills ->
        invalid(changeset, :lane, "The pilot is for Skills only.")

      is_nil(Ash.Changeset.get_attribute(changeset, :material_sha256)) ->
        invalid(
          changeset,
          :material_archive_base64,
          "Upload the Skill and examples before accepting the pilot."
        )

      true ->
        accept_pilot_wallet(changeset, actor, selected)
    end
  end

  defp accept_pilot_wallet(changeset, actor, selected) do
    wallets = signer_wallets(actor)
    payer = selected || List.first(wallets)
    treasury = PilotInvoice.treasury()

    cond do
      not Enum.any?(wallets, &Address.equal?(&1, payer)) ->
        invalid(changeset, :payer_wallet, "Select a wallet belonging to the signed-in payer.")

      is_nil(treasury) ->
        invalid(changeset, :offer, "Skills pilot checkout is unavailable.")

      Address.equal?(treasury, payer) ->
        invalid(changeset, :payer_wallet, "The customer and treasury must have separate wallets.")

      true ->
        freeze_pilot_terms(changeset, String.downcase(payer), treasury)
    end
  end

  defp freeze_pilot_terms(changeset, payer, treasury) do
    offer = Order.pilot_offer()
    cap = Order.pilot_cents()
    request_id = Ash.Changeset.get_argument(changeset, :request_id)

    fields = [
      :lane,
      :title,
      :success,
      :project_name,
      :customer_company,
      :customer_contact_name,
      :customer_contact_email,
      :material_sha256
    ]

    values = Enum.map(fields, &Ash.Changeset.get_attribute(changeset, &1))

    digest =
      :crypto.hash(:sha256, Jason.encode!([offer, cap, payer | values]))
      |> Base.encode16(case: :lower)

    changeset
    |> Ash.Changeset.force_change_attribute(:offer, offer)
    |> Ash.Changeset.force_change_attribute(:request_id, request_id)
    |> Ash.Changeset.force_change_attribute(:request_digest, digest)
    |> Ash.Changeset.force_change_attribute(:payer_wallet, payer)
    |> Ash.Changeset.force_change_attribute(:treasury_wallet, treasury)
    |> Ash.Changeset.force_change_attribute(:accepted_max_cents, cap)
    |> Ash.Changeset.force_change_attribute(:runbook, %{
      mode: :auto,
      auto_deliver: true,
      max_gpu_cents: 0
    })
    |> AshStateMachine.transition_state(:awaiting_payment)
  end

  defp signer_wallets(%{role: :agent, wallet_address: wallet}), do: [wallet]
  defp signer_wallets(%{role: :human, wallet_addresses: wallets}), do: wallets
  defp signer_wallets(_), do: []

  defp invalid(changeset, field, message),
    do: Ash.Changeset.add_error(changeset, field: field, message: message)

  defp set_requester(changeset, %{role: :agent, human_account_id: account_id, wallet_address: w})
       when is_integer(account_id) and is_binary(w) do
    changeset
    |> Ash.Changeset.force_change_attribute(:human_account_id, account_id)
    |> Ash.Changeset.force_change_attribute(:agent_wallet, String.downcase(w))
  end

  defp set_requester(changeset, %{role: :human, human_account_id: account_id})
       when is_integer(account_id) do
    Ash.Changeset.force_change_attribute(changeset, :human_account_id, account_id)
  end

  defp set_requester(changeset, _actor), do: changeset

  defp ensure_project_name(changeset) do
    case Ash.Changeset.get_attribute(changeset, :project_name) do
      name when is_binary(name) and name != "" ->
        validate_slug(changeset, name)

      _missing ->
        title = Ash.Changeset.get_attribute(changeset, :title) || "order"
        Ash.Changeset.force_change_attribute(changeset, :project_name, slugify(title))
    end
  end

  defp validate_slug(changeset, name) do
    if Regex.match?(~r/\A[a-z0-9]+(?:-[a-z0-9]+)*\z/, name) and byte_size(name) <= @slug_max do
      changeset
    else
      Ash.Changeset.add_error(
        changeset,
        field: :project_name,
        message: "must use lowercase letters, digits, and single hyphens (at most 63 chars)"
      )
    end
  end

  defp slugify(title) do
    base =
      title
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, 48)
      |> String.trim("-")

    prefix = if base == "", do: "techtree-order", else: base
    suffix = :crypto.strong_rand_bytes(3) |> Base.encode16(case: :lower)
    "#{prefix}-#{suffix}"
  end

  defp attach_materials(changeset) do
    case Ash.Changeset.get_argument(changeset, :material_archive_base64) do
      nil ->
        changeset

      "" ->
        changeset

      encoded when is_binary(encoded) and byte_size(encoded) > @max_intake_base64 ->
        Ash.Changeset.add_error(
          changeset,
          field: :material_archive_base64,
          message: "The material archive is over 5 MB."
        )

      encoded when is_binary(encoded) ->
        mode =
          if Ash.Changeset.get_argument(changeset, :offer) == Order.pilot_offer(),
            do: :skills_pilot,
            else: :intake

        with {:ok, bytes} <- Base.decode64(encoded),
             {:ok, %{sha256: sha256, size: size}} <- Package.check_intake_archive(bytes, mode) do
          changeset
          |> Ash.Changeset.force_change_attribute(:material_archive, bytes)
          |> Ash.Changeset.force_change_attribute(:material_sha256, sha256)
          |> Ash.Changeset.force_change_attribute(:material_size, size)
        else
          :error ->
            Ash.Changeset.add_error(
              changeset,
              field: :material_archive_base64,
              message: "must be valid base64"
            )

          {:error, message} ->
            Ash.Changeset.add_error(changeset, field: :material_archive_base64, message: message)
        end
    end
  end
end
