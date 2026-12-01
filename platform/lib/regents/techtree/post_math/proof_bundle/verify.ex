defmodule Regents.Techtree.PostMath.ProofBundle.Verify do
  @moduledoc "Derives every stored proof claim from the signed bundle."

  use Ash.Resource.Change

  alias Regents.Techtree.PostMath.Proof

  @impl true
  def change(%{valid?: false} = changeset, _opts, _context), do: changeset

  def change(changeset, _opts, _context) do
    if Regents.read_only?() do
      Ash.Changeset.add_error(changeset,
        field: :bundle,
        message: "formal proof submissions are disabled on this read-only preview venue",
        vars: [check: "read_only"]
      )
    else
      verify_bundle(changeset)
    end
  end

  defp verify_bundle(changeset) do
    case Proof.verify(Ash.Changeset.get_attribute(changeset, :bundle)) do
      {:ok, checked} ->
        {signed?, attributes} = Map.pop!(checked, :post_quantum_signed?)

        Ash.Changeset.force_change_attributes(
          changeset,
          Map.merge(attributes, %{
            post_quantum_signed: signed?,
            prover: checked.summary[:prover]
          })
        )

      {:error, %{check: check, message: message}} ->
        Ash.Changeset.add_error(changeset,
          field: :bundle,
          message: message,
          vars: [check: check]
        )
    end
  end
end
