defmodule RegentsWeb.AgentTools.ReturnBrief do
  @moduledoc "A read-only digest of the paired account, including partial product readings."

  alias RegentPoints.{Amount, Seasons}
  alias Regents.Products.AccountOverview
  alias RegentsWeb.Account.PointsEntries
  alias RegentsWeb.AgentTools

  def read(actor, context) do
    with {:ok, overview} <- section(AccountOverview.read_summary(actor: actor)),
         {:ok, points} <- section(RegentPoints.summary(actor: actor)),
         {:ok, stake} <- section(AgentTools.stake_position(actor: actor, context: context)) do
      {:ok, digest(overview, points_summary(points), stake)}
    end
  end

  # A missing feed leaves one section unreadable. A refused read invalidates the brief.
  defp section({:error, %Ash.Error.Forbidden{}} = refusal), do: refusal
  defp section(result), do: {:ok, result}

  def digest(overview, points, stake) do
    {highlights, fleet, agents} = overview_sections(overview)
    staking = staking_summary(stake)

    actions =
      List.flatten([
        if(staking[:claimable?],
          do: action("Review claimable balances", "staking position", "regents_stake_position"),
          else: []
        ),
        if(points[:open_daily_actions] in [nil, []],
          do: [],
          else: action("Review open Points actions", "account points", "account_points")
        ),
        fleet_follow_up(overview),
        action("Review account highlights", "account overview", "regents_account_overview")
      ])

    %{
      recommended_cadence:
        if(fleet[:needs_attention] || staking[:claimable?], do: "every_6h", else: "daily"),
      staking: staking,
      points: points,
      keyfleet: fleet,
      paired_agents: agents,
      highlights: highlights,
      next_actions: actions
    }
  end

  defp fleet_follow_up({:ok, %{keyfleet: %{needs_attention: true, primary_fleet_id: id}}})
       when is_binary(id) do
    if Regex.match?(~r/\A[a-z0-9][a-z0-9_-]{0,127}\z/, id) do
      [
        %{
          reason: "Check the paired agent’s standing and next check-in for #{id}",
          cli: "regents keyfleet fleets doctor #{id} --json",
          mcp: %{
            endpoint: "/mcp/keyfleet",
            tool: "keyfleet_fleets_doctor",
            arguments: %{input: %{fleet_id: id}}
          },
          webmcp: %{page: "/keyfleet/app", tool: "fleets_doctor", arguments: %{fleet_id: id}}
        }
      ]
    else
      []
    end
  end

  defp fleet_follow_up(_overview), do: []

  defp action(reason, command, tool) do
    %{
      reason: reason,
      cli: "regents protocol " <> command,
      mcp: %{endpoint: "/mcp", tool: tool, arguments: %{}},
      webmcp: %{tool: tool, arguments: %{}}
    }
  end

  defp points_summary({:ok, summary}) do
    phase = Seasons.phase(Seasons.at(DateTime.utc_now()))
    allowance = Enum.find(summary.allowances, &(&1.scope == "activity:account"))

    open =
      for group <- PointsEntries.todo(summary, phase),
          item <- group.items,
          item.repeats == "daily" and item.left,
          do: %{site: group.title, label: item.label}

    %{
      status: "ready",
      daily_cap_remaining: allowance && Amount.format(allowance.remaining),
      open_daily_actions: open
    }
  end

  defp points_summary({:error, _}), do: %{status: "unavailable"}

  defp overview_sections({:ok, overview}) do
    highlights = %{
      next_steps: overview.next_steps,
      autolaunch:
        Map.take(overview.autolaunch, [:status, :bids_count, :bids_to_settle_count, :drafts_count]),
      techtree: Map.take(overview.techtree, [:status, :projects_count, :watchdog_hosts_count]),
      patchbay: Map.take(overview.patchbay, [:status, :posts_count, :replies_count])
    }

    fleet =
      Map.take(overview.keyfleet, [
        :status,
        :activation_state,
        :check_ins,
        :present_keys_count,
        :idle_keys_count,
        :active_scheduled_agents_count,
        :paused_agents_count,
        :unscheduled_agents_count,
        :needs_attention
      ])

    agents =
      Map.take(overview.account, [:paired_agents_status, :paired_agents_count, :paired_agents])

    {highlights, fleet, agents}
  end

  defp overview_sections({:error, _}) do
    missing = %{status: "unavailable"}
    {missing, missing, missing}
  end

  defp staking_summary({:ok, %{position: position, claims: claims}}) do
    position
    |> Map.take([
      :read_at,
      :wallet_block_number,
      :emission_apr_percent,
      :wallet_claimable_usdc,
      :wallet_claimable_regent,
      :wallet_funded_claimable_regent
    ])
    |> Map.merge(%{
      status: "ready",
      claims: claims,
      claimable?: Enum.any?(claims, fn {_action, refusal} -> is_nil(refusal) end)
    })
  end

  defp staking_summary({:error, _}), do: %{status: "unavailable"}
end
