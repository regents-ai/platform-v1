defmodule Regents.Techtree.Projects.ManagedReceipt do
  @moduledoc """
  Checks that a new factory invoice's settlement verdict matches the measurements
  and rerun files in its delivery. Previously delivered packages keep their format.
  """

  def check(line, verdict, receipt, files) do
    if valid?(line, verdict, receipt, files),
      do: :ok,
      else:
        {:error, "The measured #{line} result and rerun files must support the stated verdict."}
  end

  defp valid?(
         :evals,
         verdict,
         %{
           "kind" => "eval",
           "cases" => cases,
           "pass_bar" => bar,
           "repeats" => repeats,
           "scorer" => "exact",
           "models" => [%{"weights" => weights}],
           "measured" => counts
         },
         files
       ) do
    with true <- probability?(bar) and matching_cases?(cases, counts, repeats),
         solved <- Map.values(counts),
         true <- Enum.all?(solved, &count?(&1, repeats)),
         true <- is_binary(weights) and String.match?(weights, ~r/\Asha256:[0-9a-f]{64}\z/),
         true <- present?(files, ["rerun/customer_test.py", "eval/source/pyproject.toml"]),
         true <- eval_controls?(cases, files) do
      passed = Enum.sum(solved) / (length(cases) * repeats) >= bar
      verdict == if(passed, do: "pass_bar_met", else: "pass_bar_not_met")
    end
  end

  defp valid?(
         :environments,
         verdict,
         %{
           "kind" => "environment",
           "tasks" => tasks,
           "required_tasks" => wanted,
           "sound_bar" => bar,
           "soundness" => measured
         } = receipt,
         files
       )
       when is_list(tasks) and is_list(measured) and is_integer(wanted) and wanted > 0 do
    expected = if length(tasks) >= wanted, do: "completed", else: "insufficient_tasks"

    with true <- sound_tasks?(tasks, measured, bar),
         true <- Enum.all?(tasks, &present?(files, ["tasks/#{&1}/task.toml"])),
         true <- diagnostic_tasks?(verdict, receipt, files),
         true <- present?(files, ["rerun/customer_test.py", "rerun/soundness.py"]) do
      verdict == expected
    end
  end

  defp valid?(
         :models,
         verdict,
         %{
           "kind" => "model",
           "inference_prompt_mode" => mode,
           "source_weights" => %{"revision" => revision},
           "cases" => cases,
           "repeats" => repeats,
           "held_out_result" => %{
             "solved" => scores,
             "p_value" => p,
             "level" => level,
             "training_bar" => bar
           }
         },
         files
       ) do
    with true <- mode in ["no_skill", "with_skill"] and pinned?(revision),
         true <- matching_cases?(cases, scores, repeats) and probability?(bar),
         true <-
           Enum.all?(scores, fn
             {_, %{"before" => a, "after" => b}} -> count?(a, repeats) and count?(b, repeats)
             _ -> false
           end),
         true <-
           present?(files, [
             "rerun/customer_test.py",
             "serve/check_prompt_mode.py",
             "serve/merge_lora.py",
             "serve/vllm.sh"
           ]),
         true <- Enum.all?(cases, &present?(files, ["cases/held-out/#{&1}.json"])) do
      gain = Enum.sum(for {_, row} <- scores, do: row["after"] - row["before"])
      supported?(verdict, gain / (length(cases) * repeats), bar, p, level)
    end
  end

  defp valid?(
         :forecasting,
         verdict,
         %{
           "kind" => "forecasting",
           "level" => level,
           "improvement_bar" => bar,
           "scoring" => %{
             "rule" => "crps",
             "p_value" => p,
             "baseline_score" => baseline,
             "candidate_score" => candidate
           },
           "signal_contract" => %{"as_of_semantics" => "strict_causal", "split_sha256" => split},
           "split" => %{"split_sha256" => split, "files" => digests}
         },
         files
       )
       when is_number(baseline) and baseline >= 0 and is_number(candidate) and candidate >= 0 and
              is_map(digests) do
    forecast_data?(files, digests) and
      present?(files, ["rerun/customer_forecast_test.py", "rerun/evaluate.py"]) and
      probability?(bar) and
      supported?(verdict, (baseline - candidate) / max(baseline, 1.0e-12), bar, p, level)
  end

  defp valid?(_, _, _, _), do: false

  defp eval_controls?(cases, files) do
    answers =
      for {"eval/source/src/" <> path, bytes} <- files,
          [_pkg, "cases", file] <- [Path.split(path)],
          Path.extname(file) == ".json",
          {:ok, %{"answer" => answer, "prompt" => prompt}} <- [Jason.decode(bytes)],
          is_binary(answer) and answer != "" and is_binary(prompt) and prompt != "",
          do: {Path.rootname(file), answer}

    with true <- Enum.sort(Enum.map(answers, &elem(&1, 0))) == Enum.sort(cases),
         bytes when is_binary(bytes) <- files["eval/accepted-controls.json"],
         {:ok, controls} when is_list(controls) <- Jason.decode(bytes) do
      answers = Map.new(answers)

      Enum.all?(controls, &valid_control?(&1, answers)) and
        Enum.uniq_by(controls, & &1["case_id"]) == controls
    else
      _ -> false
    end
  end

  defp valid_control?(%{"case_id" => id, "answer" => answer, "control" => control}, answers)
       when is_binary(answer) and is_binary(control) do
    wrong = String.replace(control, ~r/\A[\s\x1C-\x1F]+|[\s\x1C-\x1F]+\z/u, "")
    answers[id] == answer and wrong not in ["", answer]
  end

  defp valid_control?(_, _), do: false

  defp forecast_data?(files, digests) do
    Enum.all?(["train-series.csv", "held-out.csv"], fn path ->
      case files["data/" <> path] do
        nil -> false
        bytes -> Base.encode16(:crypto.hash(:sha256, bytes), case: :lower) == digests[path]
      end
    end)
  end

  defp sound_tasks?(tasks, measured, bar) do
    sound = for %{"task" => task, "sound" => true} <- measured, do: task

    probability?(bar) and bar > 0 and measured != [] and
      Enum.all?(measured, &sound_measure?(&1, bar)) and
      Enum.uniq_by(measured, & &1["task"]) == measured and Enum.sort(tasks) == Enum.sort(sound)
  end

  defp sound_measure?(%{"task" => task, "sound" => sound, "oracle" => oracle, "nop" => nop}, bar) do
    passes = probability?(oracle) and oracle >= bar and probability?(nop) and nop < bar

    is_binary(task) and (is_nil(oracle) or probability?(oracle)) and
      (is_nil(nop) or probability?(nop)) and sound == passes
  end

  defp sound_measure?(_, _), do: false

  defp diagnostic_tasks?("insufficient_tasks", receipt, files) do
    failed = for %{"task" => task, "sound" => false} <- receipt["soundness"], do: task
    diagnostic = Map.get(receipt, "diagnostic_tasks", [])

    is_list(diagnostic) and Enum.sort(diagnostic) == Enum.sort(failed) and
      Enum.all?(diagnostic, &present?(files, ["rerun/diagnostic-tasks/#{&1}/task.toml"]))
  end

  defp diagnostic_tasks?(_, _, _), do: true

  defp matching_cases?(cases, counts, repeats),
    do:
      is_list(cases) and cases != [] and is_map(counts) and is_integer(repeats) and
        repeats > 0 and Enum.sort(cases) == Enum.sort(Map.keys(counts))

  defp supported?(verdict, gain, bar, p, level) do
    expected =
      cond do
        p >= level -> "inconclusive"
        gain > 0 and gain + 1.0e-12 >= bar -> "improved"
        true -> "not_improved"
      end

    probability?(p) and probability?(level) and level > 0 and level < 1 and verdict == expected
  end

  defp count?(n, limit), do: is_integer(n) and n >= 0 and n <= limit
  defp probability?(number), do: is_number(number) and number >= 0 and number <= 1

  defp pinned?(revision),
    do: is_binary(revision) and String.match?(revision, ~r/\A[0-9a-f]{40}\z/)

  defp present?(files, paths), do: Enum.all?(paths, &(is_binary(files[&1]) and files[&1] != ""))
end
