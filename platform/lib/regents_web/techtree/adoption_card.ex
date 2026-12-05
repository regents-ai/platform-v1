defmodule RegentsWeb.Techtree.AdoptionCard do
  @moduledoc """
  A delivered Skills project's adoption card: seven short rows that tell the
  customer which version of their Skill to use, the model it was tested with, how
  to install it, what changed, its tradeoffs, how to roll it back and how to
  check it. The project's page (`RegentsWeb.Techtree.ProjectsLive`) and the
  paired agent's answer for the project
  (`RegentsWeb.Techtree.AgentAccountController.whole/1`) give the same rows.

  The card recommends the revised Skill when the project improved and the
  selected candidate is a revision. Every other Skills project keeps the
  original: one that did not improve, one with no clear difference, and a
  baseline diagnostic, whose package holds no comparison. The rows follow from
  the project's verdict and its manifest, checked when the team delivered it
  (`Regents.Techtree.Projects.Manifest`). Compatibility is a row only when the
  manifest records the setup the test ran on, so a baseline diagnostic's card
  has six.
  """

  # A difference this unlikely to come from chance alone is beyond chance.
  @beyond_chance 0.05

  @check "Run the command in rerun/README.md to repeat the test."

  @typedoc "One row of the card: its one-word term and its sentence."
  @type row :: %{term: String.t(), text: String.t()}

  @doc """
  The adoption card's rows, in order, for a delivered Skills project, and `nil`
  for a project of any other service.
  """
  @spec rows(map()) :: [row()] | nil
  def rows(%{line: :skills, manifest: manifest} = project) do
    for {term, text} <- card(choice(project), manifest["setup"]),
        text,
        do: %{term: term, text: text}
  end

  def rows(_project), do: nil

  @doc """
  Whether a final test's p-value puts its difference beyond chance. A test
  that measured none does not.
  """
  @spec beyond_chance?(number() | nil) :: boolean()
  def beyond_chance?(p_value) when is_number(p_value), do: p_value < @beyond_chance
  def beyond_chance?(nil), do: false

  defp choice(%{
         verdict: :improved,
         manifest: %{"summary" => %{"selected" => %{"candidate" => candidate}} = summary}
       })
       when candidate != "original",
       do: {:revised, summary}

  defp choice(_project), do: :original

  defp card({:revised, %{"regressions" => regressions, "p_value" => p_value}}, setup) do
    [
      {"Version", "Use the revised Skill. It is in selected/ in the download."},
      {"Compatibility", compatibility(setup)},
      {"Install", "Replace your SKILL.md with the copy in selected/."},
      {"Changes", "Compare original/ and selected/ in the download to see each edit."},
      {"Tradeoffs", worse(regressions) <> chance(p_value)},
      {"Rollback", "Put back the copy in original/."},
      {"Check", @check}
    ]
  end

  defp card(:original, setup) do
    [
      {"Version", "Keep your original Skill."},
      {"Compatibility", compatibility(setup)},
      {"Install", "Nothing to install."},
      {"Changes", "None."},
      {"Tradeoffs", "None. Nothing changes."},
      {"Rollback", "Nothing to undo."},
      {"Check", @check}
    ]
  end

  # A baseline diagnostic records no setup.
  defp compatibility(nil), do: nil

  defp compatibility(%{"model" => model}),
    do: "Tested with #{model}. Test again before using another model."

  defp worse(0), do: "No test case got worse."
  defp worse(1), do: "1 test case got worse. See Cases."
  defp worse(cases), do: "#{cases} test cases got worse. See Cases."

  defp chance(p_value),
    do: if(beyond_chance?(p_value), do: "", else: " The gain could be chance.")
end
