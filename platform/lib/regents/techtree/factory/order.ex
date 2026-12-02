defmodule Regents.Techtree.Factory.Order do
  @moduledoc """
  One Uplift Factory job order in `techtree_app.job_orders`.

  A customer (signed-in human or paired SIWA agent) requests work in one of the
  five lanes (`:skills`, `:evals`, `:environments`, `:models`, `:forecasting`) with a bounded
  material archive (`<= 5 MiB` `.tar.gz`) and optional `Runbook` policy.

  State transitions are enforced by `AshStateMachine`:
  - Prepaid pilot: `awaiting_payment` -> `paid` on a verified receipt, or `cancelled`
  - Managed: `requested` -> `checking` -> `quoted` -> `paid` | `expired`
  - `requested` | `checking` -> `refused`
  - `requested` | `checking` | `quoted` -> `cancelled`
  - `paid` -> `running` (claimed atomically by `OrderBridge`) -> `delivered` | `failed`

  Only the ordering customer (human or paired agent) reads or cancels their own
  order; only the system actor (via constant-time operator Bearer token on
  `/api/v1/techtree/factory/orders*`) lists paid orders, claims material bytes,
  or delivers a verified `uplift-package/1` or `uplift-package/2` project.
  """

  use Ash.Resource,
    otp_app: :regents,
    domain: Regents.Techtree.Factory,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshStateMachine],
    primary_read_warning?: false

  alias Regents.Account.Accounts.HumanAccount
  alias Regents.Account.Actors.System, as: SystemActor
  alias Regents.Techtree.Factory.Order.{DeliverPackage, PrepareRequest}
  alias Regents.Techtree.Factory.Runbook
  alias Regents.Techtree.Projects.Project

  @pilot "skills-pilot-v2"
  @pilot_cents 14_900

  @quote_fields "quote_amount, quote_scope, quote_expires_at, payment_reference"

  @public_fields [
    :id,
    :lane,
    :title,
    :success,
    :project_name,
    :state,
    :offer,
    :request_id,
    :payer_wallet,
    :treasury_wallet,
    :payment_log_index,
    :refund_cents,
    :refund_transaction_hash,
    :refund_log_index,
    :refunded_at,
    :accepted_max_cents,
    :amount_due_cents,
    :payment_transaction_hash,
    :quote_amount,
    :quote_scope,
    :quote_expires_at,
    :payment_reference,
    :customer_company,
    :customer_contact_name,
    :customer_contact_email,
    :agent_wallet,
    :runbook,
    :material_sha256,
    :material_size,
    :requested_at,
    :checking_at,
    :quoted_at,
    :paid_at,
    :payment_authorized_at,
    :claimed_at,
    :delivered_at,
    :refused_at,
    :expired_at,
    :cancelled_at,
    :external_job_id,
    :human_account_id,
    :delivered_project_id
  ]

  postgres do
    table "job_orders"
    schema("techtree_app")
    repo(Regents.Repo)

    migration_defaults(runbook: "fragment(\"'{}'::jsonb\")")

    check_constraints do
      check_constraint(:quote_amount, "quote_whole",
        check:
          "num_nulls(#{@quote_fields}) = 4 OR (num_nulls(#{@quote_fields}) = 0 AND quote_amount > 0)",
        message: "is set whole or not at all"
      )
    end

    custom_indexes do
      index([:quote_expires_at], where: "state = 'quoted'")
      index([:state, :paid_at], where: "state = 'paid'")
    end
  end

  state_machine do
    initial_states([:requested, :awaiting_payment])
    default_initial_state(:requested)
    extra_states([:awaiting_decision, :accepted])

    transitions do
      transition(:check, from: :requested, to: :checking)
      transition(:set_quote, from: [:requested, :checking], to: :quoted)
      transition(:refuse, from: [:requested, :checking], to: :refused)

      transition(:cancel,
        from: [:requested, :checking, :quoted, :accepted, :awaiting_payment],
        to: :cancelled
      )

      transition(:record_pilot_receipt, from: :awaiting_payment, to: :paid)
      transition(:mark_paid, from: :quoted, to: :paid)
      transition(:expire, from: :quoted, to: :expired)
      transition(:claim, from: :paid, to: :running)
      transition(:deliver, from: [:paid, :running, :awaiting_decision], to: :delivered)
      transition(:fail, from: [:paid, :running, :awaiting_decision], to: :failed)
    end
  end

  actions do
    create :request do
      accept [
        :lane,
        :title,
        :success,
        :project_name,
        :customer_company,
        :customer_contact_name,
        :customer_contact_email,
        :runbook
      ]

      argument :request_id, :uuid
      argument :payer_wallet, :string
      argument :offer, :string
      argument :accepted_max_cents, :integer
      argument :material_archive_base64, :string, allow_nil?: true, sensitive?: true

      change {RegentAgents.RequirePairing, repo: Regents.Repo}
      change PrepareRequest
    end

    read :mine do
      prepare build(select: @public_fields, sort: [requested_at: :desc, id: :desc])
    end

    read :own do
      primary? true
      prepare build(select: @public_fields)
    end

    read :pilot_by_request do
      get? true
      argument :request_id, :uuid, allow_nil?: false
      filter expr(request_id == ^arg(:request_id))
      prepare build(select: [:request_digest | @public_fields])
    end

    read :refunds_due do
      filter expr(offer == ^@pilot and refund_cents > 0 and is_nil(refunded_at))
      prepare build(select: @public_fields, sort: [requested_at: :asc])
    end

    read :bridge_list do
      argument :state, :atom,
        allow_nil?: false,
        default: :paid,
        constraints: [
          one_of: [
            :requested,
            :checking,
            :accepted,
            :awaiting_payment,
            :quoted,
            :paid,
            :running,
            :awaiting_decision,
            :delivered,
            :failed,
            :refused,
            :expired,
            :cancelled
          ]
        ]

      filter expr(
               state == ^arg(:state) and
                 (^arg(:state) != :paid or not is_nil(material_sha256))
             )

      prepare build(select: @public_fields, sort: [paid_at: :asc, requested_at: :asc])
    end

    read :bridge_get do
      get? true
      prepare build(select: @public_fields)
    end

    # Row-level Postgres FOR UPDATE lock used inside cancel and deliver
    # transactions so concurrent state transitions linearize strictly.
    read :bridge_lock do
      get? true
      prepare build(select: @public_fields, lock: "FOR UPDATE")
    end

    read :bridge_authorization do
      get? true
      prepare build(select: [:payment_authorization | @public_fields])
    end

    update :authorize_payment do
      accept [:payment_authorization]
      require_attributes [:payment_authorization]
      validate attribute_equals(:offer, @pilot)
      validate attribute_equals(:state, :awaiting_payment)
      change atomic_update(:payment_authorized_at, expr(now()))
    end

    read :bridge_materials do
      get? true
      prepare build(select: [:id, :state, :material_archive, :material_sha256])
    end

    update :check do
      accept []
      change transition_state(:checking)
      change atomic_update(:checking_at, expr(now()))
    end

    update :set_quote do
      accept [:quote_amount, :quote_scope, :quote_expires_at, :payment_reference]
      require_attributes [:quote_amount, :quote_scope, :quote_expires_at, :payment_reference]

      validate numericality(:quote_amount, greater_than: 0)

      validate compare(:quote_expires_at, greater_than: &DateTime.utc_now/0),
        message: "must be in the future"

      change transition_state(:quoted)
      change atomic_update(:quoted_at, expr(now()))
    end

    update :mark_paid do
      accept []

      validate compare(:quote_expires_at, greater_than: expr(now())),
        message: "quote has expired"

      change transition_state(:paid)
      change atomic_update(:paid_at, expr(now()))
    end

    update :record_pilot_receipt do
      accept [:payment_transaction_hash, :payment_log_index]
      require_attributes [:payment_transaction_hash, :payment_log_index]
      validate attribute_equals(:offer, @pilot)
      validate absent(:paid_at)
      change transition_state(:paid)
      change atomic_update(:paid_at, expr(now()))
    end

    update :record_cancelled_payment do
      accept [:payment_transaction_hash, :payment_log_index]
      require_attributes [:payment_transaction_hash, :payment_log_index]
      validate attribute_equals(:offer, @pilot)
      validate attribute_equals(:state, :cancelled)
      validate absent(:paid_at)
      change atomic_update(:paid_at, expr(now()))
      change atomic_update(:refund_cents, expr(accepted_max_cents))
      change atomic_update(:amount_due_cents, expr(0))
    end

    update :record_pilot_refund do
      accept [:refund_transaction_hash, :refund_log_index]
      require_attributes [:refund_transaction_hash, :refund_log_index]
      validate attribute_equals(:offer, @pilot)
      validate numericality(:refund_cents, greater_than: 0)
      validate present(:paid_at)
      validate absent(:refunded_at)
      change atomic_update(:refunded_at, expr(now()))
    end

    update :expire do
      accept []
      change transition_state(:expired)
      change atomic_update(:expired_at, expr(now()))
    end

    update :refuse do
      accept []
      change transition_state(:refused)
      change atomic_update(:refused_at, expr(now()))
    end

    update :cancel do
      accept []
      require_atomic? false

      change {RegentAgents.RequirePairing, repo: Regents.Repo}

      change fn changeset, _context ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          case lock_for_update!(changeset.domain, changeset.data.id) do
            %{state: state}
            when state in [:requested, :checking, :quoted, :accepted, :awaiting_payment] ->
              changeset

            %{state: state} ->
              Ash.Changeset.add_error(changeset,
                field: :state,
                message: "Order is in state #{state} and can no longer be cancelled."
              )

            nil ->
              Ash.Changeset.add_error(changeset, field: :id, message: "Order no longer exists.")
          end
        end)
      end

      change transition_state(:cancelled), always_atomic?: true
      change atomic_update(:cancelled_at, expr(now()))
    end

    # Atomically transitions a paid order with materials to :running in a single
    # SQL UPDATE so concurrent POST /claim calls cannot both succeed.
    update :claim do
      accept []

      validate present(:material_sha256), message: "material archive is required before claiming"
      change transition_state(:running)
      change atomic_update(:claimed_at, expr(now()))
    end

    # Atomically verifies and persists the delivered uplift-package Project and marks :delivered.
    update :deliver do
      accept []
      require_atomic? false

      argument :package_bytes, :binary, allow_nil?: false, sensitive?: true
      argument :expected_sha256, :string, allow_nil?: false
      argument :external_job_id, :string, allow_nil?: false, constraints: [max_length: 120]

      change transition_state(:delivered), always_atomic?: true
      change DeliverPackage
    end

    update :fail do
      accept []
      argument :external_job_id, :string, constraints: [max_length: 120]

      change filter(
               expr(
                 is_nil(external_job_id) or is_nil(^arg(:external_job_id)) or
                   external_job_id == ^arg(:external_job_id)
               )
             )

      change atomic_update(
               :external_job_id,
               expr(
                 if(is_nil(^arg(:external_job_id)),
                   do: external_job_id,
                   else: ^arg(:external_job_id)
                 )
               )
             )

      change atomic_update(
               :amount_due_cents,
               expr(if(offer == ^@pilot and not is_nil(paid_at), do: 0, else: amount_due_cents))
             )

      change atomic_update(
               :refund_cents,
               expr(
                 if(offer == ^@pilot and not is_nil(paid_at),
                   do: accepted_max_cents,
                   else: refund_cents
                 )
               )
             )

      change transition_state(:failed)
    end
  end

  policies do
    policy action([
             :bridge_list,
             :bridge_get,
             :bridge_authorization,
             :authorize_payment,
             :bridge_lock,
             :bridge_materials,
             :check,
             :set_quote,
             :mark_paid,
             :record_pilot_receipt,
             :record_cancelled_payment,
             :record_pilot_refund,
             :refunds_due,
             :expire,
             :refuse,
             :claim,
             :deliver,
             :fail
           ]) do
      authorize_if actor_attribute_equals(:role, :system)
    end

    policy action(:request) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Regents.Repo}
    end

    policy action([:mine, :own, :cancel, :pilot_by_request]) do
      authorize_if actor_attribute_equals(:role, :human)
      authorize_if {RegentAgents.Checks.Paired, repo: Regents.Repo}
    end

    policy action([:mine, :own, :cancel, :pilot_by_request]) do
      authorize_if expr(human_account_id == ^actor(:human_account_id))
    end
  end

  field_policies do
    private_fields :include

    field_policy [:material_archive, :payment_authorization] do
      authorize_if actor_attribute_equals(:role, :system)
    end

    field_policy :* do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :lane, :atom,
      allow_nil?: false,
      public?: true,
      constraints: [one_of: [:skills, :evals, :environments, :models, :forecasting]]

    attribute :title, :string, allow_nil?: false, public?: true, constraints: [max_length: 200]
    attribute :success, :string, allow_nil?: false, public?: true, constraints: [max_length: 2000]
    attribute :project_name, :string, public?: true, constraints: [max_length: 63]

    attribute :request_id, :uuid, public?: true
    attribute :request_digest, :string
    attribute :payment_authorization, :string, select_by_default?: false, sensitive?: true
    attribute :payment_authorized_at, :utc_datetime_usec, public?: true
    attribute :payer_wallet, :string, public?: true
    attribute :treasury_wallet, :string, public?: true
    attribute :payment_log_index, :integer, public?: true
    attribute :refund_cents, :integer, public?: true
    attribute :refund_transaction_hash, :string, public?: true
    attribute :refund_log_index, :integer, public?: true
    attribute :refunded_at, :utc_datetime_usec, public?: true
    attribute :offer, :string, public?: true
    attribute :accepted_max_cents, :integer, public?: true
    attribute :amount_due_cents, :integer, public?: true
    attribute :payment_transaction_hash, :string, public?: true

    attribute :quote_amount, :integer, public?: true
    attribute :quote_scope, :string, public?: true, constraints: [max_length: 1000]
    attribute :quote_expires_at, :utc_datetime_usec, public?: true
    attribute :payment_reference, :string, public?: true, constraints: [max_length: 120]

    attribute :customer_company, :string, public?: true, constraints: [max_length: 200]
    attribute :customer_contact_name, :string, public?: true, constraints: [max_length: 200]
    attribute :customer_contact_email, :string, public?: true, constraints: [max_length: 320]
    attribute :agent_wallet, :string, public?: true, constraints: [max_length: 64]

    attribute :runbook, Runbook, allow_nil?: false, default: %{}, public?: true

    attribute :material_archive, :binary, select_by_default?: false, sensitive?: true
    attribute :material_sha256, :string, public?: true, constraints: [max_length: 64]
    attribute :material_size, :integer, public?: true

    create_timestamp :requested_at, public?: true
    attribute :checking_at, :utc_datetime_usec, public?: true
    attribute :quoted_at, :utc_datetime_usec, public?: true
    attribute :paid_at, :utc_datetime_usec, public?: true
    attribute :claimed_at, :utc_datetime_usec, public?: true
    attribute :delivered_at, :utc_datetime_usec, public?: true
    attribute :refused_at, :utc_datetime_usec, public?: true
    attribute :expired_at, :utc_datetime_usec, public?: true
    attribute :cancelled_at, :utc_datetime_usec, public?: true

    attribute :external_job_id, :string, public?: true, constraints: [max_length: 120]

    # Retained nullable for backwards compatibility with legacy techtree.sh rows.
    attribute :agent_id, :uuid, allow_nil?: true, public?: true
  end

  relationships do
    belongs_to :human_account, HumanAccount do
      attribute_type :integer
      allow_nil? true
      public? true
    end

    belongs_to :delivered_project, Project do
      allow_nil? true
      public? true
    end
  end

  identities do
    identity :unique_pilot_request, [:human_account_id, :request_id]
    identity :unique_pilot_payment_log, [:payment_transaction_hash, :payment_log_index]
    identity :unique_pilot_refund_log, [:refund_transaction_hash, :refund_log_index]
    identity :unique_payment_reference, [:payment_reference]
  end

  @doc "The fixed Skills pilot terms the customer explicitly accepts."
  def pilot_offer, do: @pilot
  def pilot_cents, do: @pilot_cents

  def pilot_terms do
    "Submit a Skill scoring below 90% on the agreed benchmark. Pay $149 up front in USDC. That is your maximum, including compute, retries and transaction fees. If the held-out comparison shows an improvement, the final price is $149. " <>
      "If the starting Skill scores at least 90%, we skip rewriting and deliver a rerunnable baseline report. For that result, no improvement, or an inconclusive result, we refund $129 and retain $20 for the diagnostic. A failure before a valid report earns a full $149 refund. " <>
      "We test the original Skill on our local Nemotron 3 Nano 4B using exact answers and three tries per case. About half the cases measure the starting score and guide revisions, a quarter select the revision, and a quarter are held out for the final comparison, with a 75% pass bar."
  end

  def pilot_intake do
    ~S(Upload a .tar.gz up to 5 MiB containing SKILL.md beside cases/. Include at least three JSON files with distinct prompts, each with exactly these fields: {"prompt":"What is 2+2?","answer":"4","wrong":"5"}. Use a correct answer without surrounding whitespace and a different wrong answer. The files may share one enclosing folder.)
  end

  def skills_pilot?(%{offer: @pilot}), do: true
  def skills_pilot?(_), do: false

  @doc "Maps plural Techtree lane atoms to singular `OrderBridge` kind strings."
  @spec bridge_kind(atom()) :: String.t()
  def bridge_kind(:skills), do: "skill"
  def bridge_kind(:evals), do: "eval"
  def bridge_kind(:environments), do: "environment"
  def bridge_kind(:forecasting), do: "forecasting"
  def bridge_kind(:models), do: "model"

  @doc "Converts USDC millionths (`quote_amount`) to positive integer cents for `OrderBridge`."
  @spec quote_cents(integer() | nil) :: pos_integer()
  def quote_cents(amount) when is_integer(amount) and amount > 0,
    do: max(div(amount, 10_000), 1)

  def quote_cents(_other), do: 500

  @doc false
  @spec lock_for_update!(module(), Ecto.UUID.t()) :: t() | nil
  def lock_for_update!(domain, id) do
    require Ash.Query

    __MODULE__
    |> Ash.Query.for_read(:bridge_lock, %{}, actor: %SystemActor{})
    |> Ash.Query.filter(id == ^id)
    |> Ash.read_one!(domain: domain, not_found_error?: false)
  end

  @doc false
  @spec format_error(term(), String.t()) :: String.t()
  def format_error(%{errors: errors}, fallback) when is_list(errors) do
    errors
    |> Enum.flat_map(fn
      %{errors: nested} when is_list(nested) ->
        [format_error(%{errors: nested}, "")]

      %{field: field, message: msg} when not is_nil(field) and is_binary(msg) ->
        ["#{field}: #{msg}"]

      %{message: msg} when is_binary(msg) ->
        [msg]

      _other ->
        []
    end)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
    |> case do
      [] -> fallback
      messages -> Enum.join(messages, "; ")
    end
  end

  def format_error(%{message: message}, _fallback) when is_binary(message), do: message
  def format_error(message, _fallback) when is_binary(message), do: message
  def format_error(_error, fallback), do: fallback
end
