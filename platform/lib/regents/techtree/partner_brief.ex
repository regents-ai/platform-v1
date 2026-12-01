defmodule Regents.Techtree.PartnerBrief.Metric do
  @moduledoc "One top-line empirical telemetry figure on a partner engineering brief."

  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :value, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :label, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :note, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :href, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
  end

  actions do
    defaults [:read, create: :*]
  end
end

defmodule Regents.Techtree.PartnerBrief.EvidenceRow do
  @moduledoc "One baseline-to-result comparison row inside a partner finding."

  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :label, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :baseline, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :result, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :delta, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
  end

  actions do
    defaults [:read, create: :*]
  end
end

defmodule Regents.Techtree.PartnerBrief.Finding do
  @moduledoc """
  One vetted engineering or empirical finding included on a partner brief,
  paired with its measured before/after evidence table, reproduction pointer,
  and explicit scope caveat.
  """

  use Ash.Resource, data_layer: :embedded

  alias Regents.Techtree.PartnerBrief.EvidenceRow

  attributes do
    attribute :id, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :lane, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :eyebrow, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :title, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :stat_badge, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :summary, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :evidence_rows, {:array, EvidenceRow}, public?: true, allow_nil?: false, default: []
    attribute :reproduction_hint, :string, public?: true, allow_nil?: false
    attribute :caveat, :string, public?: true, allow_nil?: false
    attribute :experiment_id, :string, public?: true
    attribute :formal_module, :string, public?: true
  end

  actions do
    defaults [:read, create: :*]
  end
end

defmodule Regents.Techtree.PartnerBrief.StackIntegration do
  @moduledoc "One upstream library, model, or prover exercised in the partner brief."

  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :name, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :maker, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :repo_url, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]

    attribute :status, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: [:tested, :shipped]]

    attribute :role, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :proof_note, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
  end

  actions do
    defaults [:read, create: :*]
  end
end

defmodule Regents.Techtree.PartnerBrief.ScopeExclusion do
  @moduledoc "An internal result intentionally withheld from the partner brief, with why."

  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :item, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :reason, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
  end

  actions do
    defaults [:read, create: :*]
  end
end

defmodule Regents.Techtree.PartnerBrief do
  @moduledoc """
  Typed Ash embedded resource representing an engineering partner brief under
  `/techtree/building-on-<partner>` (currently `:primeintellect` and `:nvidia`).

  Each brief is validated through Ash attributes and constraints and cross-linked
  at read time to live entries in `Regents.Techtree.Experiments` and
  `Regents.Techtree.PostMath.Registry` so published numbers, SHA-256 receipts,
  and signed post-quantum proof digests never drift from `/techtree/results` or
  `/techtree/formal`.
  """

  use Ash.Resource, data_layer: :embedded

  alias __MODULE__.{Finding, Metric, ScopeExclusion, StackIntegration}

  attributes do
    attribute :slug, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: [:primeintellect, :nvidia]]

    attribute :path, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]

    attribute :partner_name, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :eyebrow, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :title, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :promise, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]
    attribute :more, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]

    attribute :description, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :shape, :integer, public?: true, allow_nil?: false, constraints: [min: 0, max: 8]
    attribute :icon, :string, public?: true, allow_nil?: false, constraints: [min_length: 1]

    attribute :primary_cta_label, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :primary_cta_href, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :other_partner_slug, :atom,
      public?: true,
      allow_nil?: false,
      constraints: [one_of: [:primeintellect, :nvidia]]

    attribute :other_partner_label, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :other_partner_href, :string,
      public?: true,
      allow_nil?: false,
      constraints: [min_length: 1]

    attribute :metrics, {:array, Metric}, public?: true, allow_nil?: false, default: []
    attribute :findings, {:array, Finding}, public?: true, allow_nil?: false, default: []
    attribute :stack, {:array, StackIntegration}, public?: true, allow_nil?: false, default: []
    attribute :exclusions, {:array, ScopeExclusion}, public?: true, allow_nil?: false, default: []
    attribute :next_anchor_note, :string, public?: true, allow_nil?: false

    attribute :linked_experiment_ids, {:array, :string},
      public?: true,
      allow_nil?: false,
      default: []

    attribute :linked_formal_modules, {:array, :string},
      public?: true,
      allow_nil?: false,
      default: []

    attribute :contact_line, :string, public?: true, allow_nil?: false
    attribute :mailto_subject, :string, public?: true, allow_nil?: false
    attribute :mailto_body, {:array, :string}, public?: true, allow_nil?: false, default: []
  end

  actions do
    defaults [:read, create: :*]
  end
end
