defmodule Regents.Products.AccountOverview.Points do
  @moduledoc "The daily actions and remaining allowance shown in the account and return brief."
  alias RegentPoints.{Amount, Rules, Seasons}

  def overview(summary) do
    allowance = daily_room(summary)
    phase = Seasons.phase(Seasons.at(DateTime.utc_now()))

    open =
      for group <- todo(summary, phase),
          item <- group.items,
          item.repeats == "daily" and item.left,
          do: %{site: group.title, label: item.label}

    %{
      status: "ready",
      daily_cap_remaining: allowance && Amount.format(allowance.remaining),
      open_daily_actions: open
    }
  end

  defp daily_room(summary), do: Enum.find(summary.allowances, &(&1.scope == "activity:account"))

  def todo(_summary, :ended), do: []
  def todo(summary, phase), do: groups(summary, phase == :running)

  defp groups(summary, open?) do
    room = daily_room(summary)

    for %{site: site, rules: rules} <- Rules.groups() do
      %{title: site, items: Enum.map(rules, &item(&1, summary, room, open?))}
    end
  end

  @repeats %{"milestone" => "once", "activity" => "daily"}

  # Before the first season an action carries no points and nothing is done or left.
  defp item(%{"id" => id, "category" => category} = rule, summary, room, open?) do
    item = %{
      id: id,
      label: Rules.label(id),
      repeats: Map.fetch!(@repeats, category),
      points: false,
      done: false,
      left: false
    }

    if open?, do: Map.merge(item, earning(rule, Map.fetch!(summary.done, id), room)), else: item
  end

  defp earning(%{"category" => "milestone", "points" => points}, %{times: times}, _room),
    do: %{points: to_string(points), done: times >= 1, left: times == 0}

  # A daily action stays to do until today's count is used, unless the daily limit
  # this site reads is spent.
  defp earning(
         %{"category" => "activity", "points" => points, "count" => of},
         %{times: times},
         room
       )
       when is_integer(of) do
    %{
      points: to_string(points),
      note: "#{times} of #{of} today",
      done: times >= of,
      left: times < of and not match?(%{remaining: 0}, room)
    }
    |> then(&if of > 1, do: Map.put(&1, :count, %{done: times, of: of}), else: &1)
  end
end
