defmodule RegentsWeb.Techtree.Components.Enquiry do
  @moduledoc """
  The enquiry form in the Contact section of the home page and every service's
  page: a visitor's name, work email and company, the service (already chosen on
  a service's page) and what they want to improve, sent through
  `Regents.Techtree.Enquiries.Enquiry`'s `send` action, signed in or not. Each field is
  checked when the person leaves it, never while they type; after Send, the
  keyboard goes to the first field to fix (`assets/js/hooks/enquiry_form.ts`).
  Once sent, the form gives way to a short note of what happens next, and the
  keyboard moves to it.

  A field people never see or reach (`website`) catches programs that fill in
  every field: when it holds anything, the note shows and nothing is kept.

  The page passes `service` (an id from `Regents.Techtree.Enquiries.Enquiry.services/0`,
  or nil to let the visitor choose) and its `client_key`, which the enquiry's
  allowance counts.
  """

  use RegentsWeb, :live_component

  alias Regent.Primitives
  alias Regents.Techtree.Enquiries
  alias Regents.Techtree.Enquiries.Enquiry
  alias RegentsWeb.FormErrors
  alias RegentsWeb.Techtree.Services

  @impl true
  def mount(socket) do
    services = for id <- Enquiry.services(), do: {Services.fetch!(id).name, id}
    {:ok, assign(socket, services: services, sent?: false)}
  end

  @impl true
  def update(assigns, socket) do
    socket = assign(socket, Map.take(assigns, [:id, :service, :client_key]))

    # The first render builds the form; a later one keeps what is typed.
    if socket.assigns[:form],
      do: {:ok, socket},
      else: {:ok, assign(socket, :form, new_form(socket.assigns))}
  end

  @impl true
  def handle_event("validate", %{"enquiry" => params}, socket) do
    params = service_params(socket.assigns.service, params)
    {:noreply, assign(socket, :form, AshPhoenix.Form.validate(socket.assigns.form, params))}
  end

  def handle_event("send", _params, %{assigns: %{sent?: true}} = socket), do: {:noreply, socket}

  # Filled in by a program, not a person: it sees the note, and nothing is kept.
  def handle_event("send", %{"website" => trap}, socket) when trap != "",
    do: {:noreply, assign(socket, :sent?, true)}

  def handle_event("send", %{"enquiry" => params}, socket) do
    params = service_params(socket.assigns.service, params)

    case AshPhoenix.Form.submit(socket.assigns.form, params: params) do
      {:ok, _enquiry} ->
        {:noreply, assign(socket, :sent?, true)}

      {:error, form} ->
        {:noreply,
         socket
         |> assign(:form, form)
         |> push_event("enquiry-refused", %{id: "#{socket.assigns.id}-form"})}
    end
  end

  defp service_params(:skills, params), do: Map.put(params, "service", "skills")
  defp service_params(_service, params), do: params

  defp new_form(assigns) do
    Enquiries.form_to_send_enquiry(
      as: "enquiry",
      params: if(assigns.service, do: %{"service" => Atom.to_string(assigns.service)}, else: %{}),
      context: %{client_key: assigns.client_key}
    )
    |> to_form()
  end

  # A refusal of the whole form, such as too many in an hour, rather than of one field.
  defp refusals(form), do: for({:_form, {message, _vars}} <- form.errors, do: message)

  @impl true
  def render(assigns) do
    ~H"""
    <section id={@id} class="mk-enquiry" aria-labelledby={"#{@id}-title"}>
      <h3 id={"#{@id}-title"} class="mk-enquiry__title">
        {if @service == :skills, do: "Skills pilot request", else: "Inquiry"}
      </h3>
      <p :if={@service == :skills && !@sent?}>
        Requesting the pilot is free. If you go ahead, you pay up to $149, including compute and retries.
        You receive a report you can rerun whether or not the Skill improves. Without a verified gain,
        Sean refunds $129 and retains $20 for the completed diagnostic. If the run fails before
        a valid report, he refunds the full $149.
      </p>
      <div
        :if={@sent?}
        id={"#{@id}-sent"}
        class="mk-enquiry__sent"
        tabindex="-1"
        phx-mounted={JS.focus()}
      >
        <p class="mk-enquiry__done">
          <Regent.Icons.icon name="circle-check" /> Sent
        </p>
        <p :if={@service == :skills}>
          Sean will reply by email, usually within two working days, to agree on the benchmark
          and confirm your Regent account and its linked paying wallet. He'll send you a private
          order link where you can upload your Skill and examples and authorize the invoice.
        </p>
        <p :if={@service != :skills}>
          Thank you. We reply by email, usually within two working days.
        </p>
        <p class="mk-enquiry__more">
          To add anything, write to <a href="mailto:build@regents.sh">build@regents.sh</a>.
        </p>
      </div>
      <.form
        :if={!@sent?}
        for={@form}
        id={"#{@id}-form"}
        class="mk-enquiry__fields"
        novalidate
        phx-change="validate"
        phx-submit="send"
        phx-target={@myself}
        phx-hook="EnquiryForm"
      >
        <Primitives.field
          :let={field}
          id={"#{@id}-name"}
          label="Name"
          errors={FormErrors.messages(@form[:name])}
        >
          <input
            id={field.id}
            name={@form[:name].name}
            value={@form[:name].value}
            maxlength="100"
            autocomplete="name"
            aria-required="true"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          />
        </Primitives.field>
        <Primitives.field
          :let={field}
          id={"#{@id}-email"}
          label={if @service == :skills, do: "Email", else: "Work email"}
          errors={FormErrors.messages(@form[:email])}
        >
          <input
            id={field.id}
            type="email"
            name={@form[:email].name}
            value={@form[:email].value}
            maxlength="254"
            autocomplete="email"
            spellcheck="false"
            aria-required="true"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          />
        </Primitives.field>
        <Primitives.field
          :let={field}
          id={"#{@id}-company"}
          label={if @service == :skills, do: "Company or project", else: "Company"}
          errors={FormErrors.messages(@form[:company])}
        >
          <input
            id={field.id}
            name={@form[:company].name}
            value={@form[:company].value}
            maxlength="100"
            autocomplete="organization"
            aria-required="true"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          />
        </Primitives.field>
        <input :if={@service == :skills} type="hidden" name={@form[:service].name} value="skills" />
        <Primitives.field
          :let={field}
          :if={@service != :skills}
          id={"#{@id}-service"}
          label="Service"
          errors={FormErrors.messages(@form[:service])}
        >
          <select
            id={field.id}
            name={@form[:service].name}
            aria-required="true"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          >
            <option :if={!@service} value="">Choose one</option>
            {Phoenix.HTML.Form.options_for_select(@services, @form[:service].value)}
          </select>
        </Primitives.field>
        <Primitives.field
          :let={field}
          id={"#{@id}-goal"}
          label={if @service == :skills, do: "What should your Skill do better?", else: "Goal"}
          class="mk-enquiry__wide"
          errors={FormErrors.messages(@form[:goal])}
        >
          <textarea
            id={field.id}
            name={@form[:goal].name}
            rows="5"
            maxlength="2000"
            aria-required="true"
            phx-debounce="blur"
            aria-invalid={field.aria_invalid}
            aria-describedby={field.described_by}
          >{@form[:goal].value}</textarea>
          <:hint>
            <%= if @service == :skills do %>
              Describe the task and how you judge a good answer. Sean will request your files privately.
            <% else %>
              Describe the repeated workflow, your current model, rough volume/cost, and whether you
              already have examples or an eval.
            <% end %>
          </:hint>
        </Primitives.field>
        <div hidden>
          <label for={"#{@id}-website"}>Website</label>
          <input id={"#{@id}-website"} name="website" autocomplete="off" />
        </div>
        <Primitives.notice
          :for={refusal <- refusals(@form)}
          tone="error"
          class="mk-enquiry__wide"
        >
          {refusal}
        </Primitives.notice>
        <Primitives.button type="submit" class="mk-enquiry__send" phx-disable-with="Sending…">
          {if @service == :skills, do: "Send pilot request", else: "Send"}
        </Primitives.button>
      </.form>
    </section>
    """
  end
end
