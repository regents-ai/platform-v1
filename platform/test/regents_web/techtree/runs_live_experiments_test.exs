defmodule RegentsWeb.Techtree.RunsLiveExperimentsTest do
  use ExUnit.Case, async: false
  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias Regents.Techtree.Experiments
  alias RegentsWeb.Endpoint
  alias RegentsWeb.Techtree.RunsLive

  describe "Regents.Techtree.Experiments catalog" do
    test "loads and strictly validates the shipped catalog" do
      experiments = Experiments.list()
      assert length(experiments) >= 9

      ids = Enum.map(experiments, & &1.id)
      assert length(ids) == length(Enum.uniq(ids))

      assert Enum.any?(experiments, &(&1.id == "c7-cloak-pi-admission-solpi-z3"))
      assert Enum.any?(experiments, &(&1.id == "c7-autofa-pq-agentskills-relay"))
      assert Enum.any?(experiments, &(&1.id == "c6-exp6b-forecasting-real"))
      assert Enum.any?(experiments, &(&1.id == "c6-exp6c-proper-scoring-calibration"))
      assert Enum.any?(experiments, &(&1.id == "c6-exp6d-oss-transfer-mlx-scaling"))
      assert Enum.any?(experiments, &(&1.id == "c6-exp6e-factory-gatekeeper-redteam"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp1-crypto-patch-ops"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp2-cloak-shield-4b"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp3-incident-to-skill"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp4-cbom-auditor-14b"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp5-crypto-agility-rl"))
      assert Enum.any?(experiments, &(&1.id == "c5-exp6-agent-trust-agility"))
      assert Enum.any?(experiments, &(&1.id == "c4-proof-a-qwen3-14b-dependabot"))
      assert Enum.any?(experiments, &(&1.id == "c4-proof-b-multiturn-ops-rl"))

      summary = Experiments.summarize(experiments)
      assert summary.count == length(experiments)
      assert summary.post_crypto_count >= 8
      assert summary.core_factory_count >= 8
      assert summary.held_out_trials > 10_000
      assert summary.cu_spent > 0.0
    end

    test "normalizes untrusted filter parameters and filters by track and lane" do
      experiments = Experiments.list()

      assert Experiments.normalize_track("post_crypto") == "post_crypto"
      assert Experiments.normalize_track("malicious<script>") == "all"
      assert Experiments.normalize_lane("environments") == "environments"
      assert Experiments.normalize_lane("forecasting") == "forecasting"
      assert Experiments.normalize_lane("../../etc/passwd") == "all"

      forecasting = Experiments.filter(experiments, "all", "forecasting")
      assert Enum.any?(forecasting, &(&1.id == "c6-exp6b-forecasting-real"))
      assert Enum.all?(forecasting, &("forecasting" in &1.lanes))

      post_crypto = Experiments.filter(experiments, "post_crypto", "all")
      assert post_crypto != []
      assert Enum.all?(post_crypto, &(&1.track == "post_crypto"))

      post_crypto_envs = Experiments.filter(experiments, "post_crypto", "environments")
      assert Enum.any?(post_crypto_envs, &(&1.id == "c5-exp5-crypto-agility-rl"))
      assert Enum.all?(post_crypto_envs, &("environments" in &1.lanes))
    end
  end

  describe "GET /techtree/results HTTP HTML & LiveView state transitions" do
    test "renders Factory Experiments alongside Published Results with valid DOM structure" do
      conn =
        Plug.Test.conn(:get, "/techtree/results")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      html = conn.resp_body
      {:ok, doc} = Floki.parse_document(html)

      assert Floki.find(doc, "#factory-experiments") != []
      assert Floki.find(doc, "#published-results") != []
      assert Floki.find(doc, "#more") != []
      assert Floki.find(doc, "#exp-kpi-count") != []
      assert Floki.find(doc, "#experiment-c7-cloak-pi-admission-solpi-z3") != []
      assert Floki.find(doc, "#experiment-c7-autofa-pq-agentskills-relay") != []
      assert Floki.find(doc, "#experiment-c5-exp1-crypto-patch-ops") != []
      assert Floki.find(doc, "#experiment-c5-exp2-cloak-shield-4b") != []
      assert Floki.find(doc, "#experiment-c5-exp3-incident-to-skill") != []
      assert Floki.find(doc, "#experiment-c5-exp4-cbom-auditor-14b") != []
      assert Floki.find(doc, "#experiment-c5-exp5-crypto-agility-rl") != []
      assert Floki.find(doc, "#experiment-c5-exp6-agent-trust-agility") != []

      # Drawers start collapsed by default
      assert Floki.find(doc, "#drawer-experiment-c5-exp4-cbom-auditor-14b") == []
    end

    test "filters by track and lane, toggles individual and all drawers, and ignores unknown IDs" do
      {:ok, socket} = RunsLive.Index.mount(%{}, %{}, %Phoenix.LiveView.Socket{})

      {:noreply, socket} =
        RunsLive.Index.handle_params(%{}, "http://localhost/techtree/results", socket)

      total = length(socket.assigns.experiments)
      assert length(socket.assigns.visible_experiments) == total

      # Filter to Post-Cryptography track
      {:noreply, socket} =
        RunsLive.Index.handle_event("filter_experiments", %{"track" => "post_crypto"}, socket)

      assert socket.assigns.exp_track == "post_crypto"
      assert Enum.all?(socket.assigns.visible_experiments, &(&1.track == "post_crypto"))
      html = rendered_to_string(RunsLive.Index.render(socket.assigns))
      assert html =~ "CBOM-Auditor-14B"
      assert html =~ "CloakShield-4B"
      refute html =~ "experiment-c4-proof-a-qwen3-14b-dependabot"

      # Compose with Environments lane filter
      {:noreply, socket} =
        RunsLive.Index.handle_event("filter_experiments", %{"lane" => "environments"}, socket)

      assert socket.assigns.exp_lane == "environments"

      assert Enum.any?(
               socket.assigns.visible_experiments,
               &(&1.id == "c5-exp5-crypto-agility-rl")
             )

      refute Enum.any?(socket.assigns.visible_experiments, &(&1.id == "c5-exp4-cbom-auditor-14b"))

      # Reset filters
      {:noreply, socket} = RunsLive.Index.handle_event("reset_experiments", %{}, socket)
      assert length(socket.assigns.visible_experiments) == total

      # Open CBOM-Auditor-14B breakdown & receipts drawer
      {:noreply, socket} =
        RunsLive.Index.handle_event(
          "toggle_experiment",
          %{"id" => "c5-exp4-cbom-auditor-14b"},
          socket
        )

      opened_html = rendered_to_string(RunsLive.Index.render(socket.assigns))
      assert opened_html =~ "drawer-experiment-c5-exp4-cbom-auditor-14b"
      assert opened_html =~ "p2_lattice (CIRG single-assumption ML-KEM/ML-DSA)"
      assert opened_html =~ "a3096ae63b9f5da6bef23867761c8b618858e73ff5a27f3361b1c47c1f5b6e41"
      assert opened_html =~ "Honest caveats"

      # Unknown ID is rejected without growing MapSet
      before_size = MapSet.size(socket.assigns.expanded_experiments)

      {:noreply, socket} =
        RunsLive.Index.handle_event("toggle_experiment", %{"id" => "not-a-real-id"}, socket)

      assert MapSet.size(socket.assigns.expanded_experiments) == before_size

      # Expand all then collapse all
      {:noreply, socket} = RunsLive.Index.handle_event("toggle_all_experiments", %{}, socket)
      assert MapSet.size(socket.assigns.expanded_experiments) == total

      {:noreply, socket} = RunsLive.Index.handle_event("toggle_all_experiments", %{}, socket)
      assert MapSet.size(socket.assigns.expanded_experiments) == 0
    end
  end

  describe "GET /techtree/results (Accept: text/markdown)" do
    test "includes Factory Experiments summary in the Markdown response" do
      conn =
        Plug.Test.conn(:get, "/techtree/results")
        |> Plug.Conn.put_req_header("accept", "text/markdown")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      assert conn.resp_body =~ "## Factory Experiments"
      assert conn.resp_body =~ "CBOM-Auditor-14B"
      assert conn.resp_body =~ "CloakShield-4B"
      assert conn.resp_body =~ "crypto-agility-migrate-v1"
    end
  end
end
