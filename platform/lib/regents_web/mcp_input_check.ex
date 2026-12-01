defmodule RegentsWeb.McpInputCheck do
  @moduledoc "Check hosted tool arguments before execution and return the owning product's refusal."
  alias RegentsWeb.{Autolaunch, Keyfleet, Patchbay, Techtree}

  @autolaunch [
    Autolaunch.AgentTools,
    Regents.Autolaunch,
    Regents.Autolaunch.CoveredCalls,
    Regents.Autolaunch.Earn
  ]

  def check(%AshAi.Tool{domain: domain} = tool, arguments, context)
      when domain in [Keyfleet.AgentTools, Regents.Keyfleet.Graph] do
    Keyfleet.ToolErrors.check_input(tool, arguments, context)
  end

  def check(
        %AshAi.Tool{resource: resource, action: %{name: action, arguments: fields}} = tool,
        arguments,
        context
      ) do
    research? =
      resource == Autolaunch.AgentTools.Market and action in [:strategy_plan, :trade_spreads]

    with {:ok, input} <- input(arguments),
         true <- valid_fields?(input, fields, research?),
         %{valid?: true} <-
           Ash.ActionInput.for_action(resource, action, input, actor: context[:actor]) do
      {:ok, arguments}
    else
      _ -> {:error, refusal(tool, arguments)}
    end
  end

  defp input(%{"input" => %{} = input} = args) when map_size(args) == 1, do: {:ok, input}
  defp input(%{} = args) when map_size(args) == 0, do: {:ok, %{}}
  defp input(_), do: :error

  @doc false
  def valid_fields?(input, fields, research? \\ false),
    do: Enum.all?(input, &valid_field?(&1, fields, research?))

  defp valid_field?({name, value}, fields, research?) do
    case Enum.find(fields, &(Atom.to_string(&1.name) == name)) do
      nil ->
        false

      field when is_nil(value) ->
        field.allow_nil?

      %{type: Ash.Type.Union} when research? and is_binary(value) ->
        match?({:ok, %{}}, Jason.decode(value))

      %{type: Ash.Type.Union} when research? ->
        is_map(value)

      %{type: Ash.Type.Union, name: :amount} ->
        valid_amount_units?(value)

      field ->
        json_type?(field.type, value)
    end
  end

  defp valid_amount_units?(value) when is_integer(value), do: value >= 1

  defp valid_amount_units?(value) when is_binary(value),
    do: Regex.match?(~r/\A[1-9][0-9]{0,30}\z/, value)

  defp valid_amount_units?(_value), do: false

  defp json_type?(Ash.Type.Integer, value), do: is_integer(value)

  defp json_type?(type, value) when type in [Ash.Type.String, Ash.Type.Atom, Ash.Type.UUID],
    do: is_binary(value)

  defp json_type?(Ash.Type.Boolean, value), do: is_boolean(value)
  defp json_type?(_type, _value), do: true

  defp refusal(%{domain: domain, resource: resource, action: %{name: name}}, args)
       when domain in @autolaunch, do: Autolaunch.ToolErrors.input_refusal(resource, name, args)

  defp refusal(%{action: %{name: :read_offer_campaign}}, _args),
    do:
      invalid(
        "A campaign ID is required.",
        "Use the 0x-prefixed lowercase campaign ID from a paid offer."
      )

  defp refusal(%{action: %{name: :pair_identity}}, _args),
    do: Jason.encode!(%{error: RegentMCPAgents.pairing_input_refusal()})

  defp refusal(%{domain: Regents.Account.Agents}, _args),
    do: Jason.encode!(RegentMCPAgents.Tools.refusal())

  defp refusal(%{action: %{name: :points}}, _args) do
    invalid(
      "The query parameters are invalid.",
      "Check the request against #{RegentsWeb.PublicDocuments.url("/openapi.json")}. An unknown parameter or value is refused. Sending the same request again will not help."
    )
  end

  defp refusal(%{domain: Regents.Messages}, _args), do: invalid_message()
  defp refusal(%{action: %{name: :leave_message}}, _args), do: invalid_message()

  defp refusal(%{domain: Regents.Products.AccountOverview}, _args),
    do: Jason.encode!(RegentMCPAgents.Tools.refusal())

  defp refusal(%{domain: domain, action: %{name: action}}, _args) do
    product =
      case domain do
        Techtree.AgentTools -> "Techtree"
        Patchbay.AgentTools -> "Patchbay"
        _ -> "Regents"
      end

    invalid(
      "The #{product} tool received invalid input.",
      "Use the inputs in the hosted tool schema for #{action}."
    )
  end

  defp invalid_message do
    Jason.encode!(%{
      error: %{
        code: "invalid_input",
        message: "The message fields are invalid.",
        hint: "Check topic, body, reply_to, and operation_id against the tool schema."
      }
    })
  end

  defp invalid(message, hint),
    do: Jason.encode!(%{error: %{code: "invalid_request", message: message, hint: hint}})
end
