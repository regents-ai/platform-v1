defmodule Regents.Techtree.Projects.Package.Verified do
  @moduledoc """
  Opaque proof produced exclusively by `Regents.Techtree.Projects.Package.read/2`
  so callers delivering an already-verified archive inside a database
  transaction do not re-gunzip, re-scan, or re-hash the bytes.
  """

  @enforce_keys [:manifest, :rerun_test, :report, :sha256, :size, :bytes, :line]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          manifest: map(),
          rerun_test: map() | nil,
          report: String.t(),
          sha256: String.t(),
          size: pos_integer(),
          bytes: binary(),
          line: :skills | :evals | :environments | :models | :forecasting
        }
end
