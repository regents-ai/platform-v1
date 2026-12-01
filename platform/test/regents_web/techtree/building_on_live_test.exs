defmodule RegentsWeb.Techtree.BuildingOnLiveTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest, only: [rendered_to_string: 1]

  alias Regents.Techtree.{Experiments, PartnerBrief, PartnerBriefs}
  alias Regents.Techtree.PostMath.Registry
  alias RegentsWeb.{Endpoint, PublicDocuments}
  alias RegentsWeb.Techtree.{BuildingOnLive, Layouts}

  describe "Regents.Techtree.PartnerBriefs Ash resource contract" do
    test "validates both partner briefs via Ash embedded resources and rejects invalid slugs" do
      assert {:ok, %PartnerBrief{slug: :primeintellect} = pi} =
               PartnerBriefs.fetch(:primeintellect)

      assert {:ok, %PartnerBrief{slug: :primeintellect}} = PartnerBriefs.fetch("primeintellect")
      assert {:ok, %PartnerBrief{slug: :nvidia} = nv} = PartnerBriefs.fetch(:nvidia)
      assert {:ok, %PartnerBrief{slug: :nvidia}} = PartnerBriefs.fetch("nvidia")
      assert {:error, :not_found} = PartnerBriefs.fetch(:unknown_partner)
      assert {:error, :not_found} = PartnerBriefs.fetch("unknown")

      assert {:error, _reason} = PartnerBriefs.build(%{slug: :invalid_slug})
      assert [_, _] = PartnerBriefs.all()
      assert PartnerBriefs.path(:primeintellect) == "/techtree/building-on-primeintellect"
      assert PartnerBriefs.path(:nvidia) == "/techtree/building-on-nvidia"

      assert [_, _, _, _] = pi.metrics
      assert [_, _, _, _] = pi.findings
      assert pi.exclusions != []

      assert [_, _, _, _] = nv.metrics
      assert [_, _, _, _] = nv.findings
      assert nv.exclusions != []

      for brief <- [pi, nv], metric <- brief.metrics do
        refute Regex.match?(~r/\A\d+\s*\/\s*\d+\z/, metric.value),
               "Headline metric #{inspect(metric.value)} on #{brief.slug} should not be an N/N count"

        assert String.starts_with?(metric.href, "/techtree/") or
                 String.starts_with?(metric.href, "#")

        if String.starts_with?(metric.href, "/techtree/results") do
          assert metric.href =~ ~r|\A/techtree/results\?open=[a-z0-9-]+#experiment-[a-z0-9-]+\z|,
                 "Results telemetry href #{inspect(metric.href)} should deep-link with ?open=<id>#experiment-<id>"
        end
      end
    end

    test "every linked experiment ID and formal module resolves against live Techtree catalogs" do
      all_experiment_ids = Experiments.list() |> MapSet.new(& &1.id)

      all_formal_modules =
        Registry.list(prover: "everystate") |> MapSet.new(& &1.summary.spec_module)

      for brief <- PartnerBriefs.all() do
        for id <- brief.linked_experiment_ids do
          assert MapSet.member?(all_experiment_ids, id),
                 "Unknown experiment id #{inspect(id)} in #{brief.slug}"
        end

        for mod <- brief.linked_formal_modules do
          assert MapSet.member?(all_formal_modules, mod),
                 "Unknown formal module #{inspect(mod)} in #{brief.slug}"
        end

        assert length(PartnerBriefs.linked_experiments(brief)) ==
                 length(brief.linked_experiment_ids)

        assert length(PartnerBriefs.linked_proofs(brief)) ==
                 length(brief.linked_formal_modules)
      end
    end

    test "registers descriptions, llms.txt links, and sitemap entries for both routes" do
      assert Layouts.description("/techtree/building-on-primeintellect") =~ "prime-rl"
      assert Layouts.description("/techtree/building-on-nvidia") =~ "OpenShell"

      sitemap = PublicDocuments.sitemap()
      assert sitemap =~ "/techtree/building-on-primeintellect"
      assert sitemap =~ "/techtree/building-on-nvidia"

      llms = RegentsWeb.Techtree.PublicDocuments.llms("https://regents.sh")
      assert llms =~ "https://regents.sh/techtree/building-on-primeintellect"
      assert llms =~ "https://regents.sh/techtree/building-on-nvidia"
    end
  end

  describe "HTTP HTML, Markdown mirrors, and LiveView interactions" do
    test "GET /techtree/building-on-primeintellect renders HTTP 200 HTML with verified sections" do
      conn =
        Plug.Test.conn(:get, "/techtree/building-on-primeintellect")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      assert {:ok, doc} = Floki.parse_document(conn.resp_body)

      assert Floki.find(doc, "#partner-opening") != []
      assert Floki.find(doc, "#telemetry") != []
      assert Floki.find(doc, "#finding-prime-rl-live-gpu-footguns") != []
      assert Floki.find(doc, "#finding-post-merge-serving-and-lora-soup") != []
      assert Floki.find(doc, "#finding-stage2-kl-fp32-drgrpo-recovery") != []
      assert Floki.find(doc, "#finding-harbor-soundness-and-prompt-alignment") != []
      assert Floki.find(doc, "#formal-proof-FactorySpendLease") != []
      assert Floki.find(doc, "#receipt-c4-proof-b-multiturn-ops-rl") != []
      assert Floki.find(doc, "#honest-scope") != []

      assert conn.resp_body =~ "Building on Prime Intellect"
      assert conn.resp_body =~ "7.5× in 7.5 min"
      assert conn.resp_body =~ "89.7%"
      assert conn.resp_body =~ "93% broken"
      assert conn.resp_body =~ "240× faster"
      assert [_, _, _, _] = Floki.find(doc, ".bo-tally__cta")
      assert conn.resp_body =~ "Result &amp; Trace"
      assert conn.resp_body =~ "/techtree/building-on-nvidia"

      assert conn.resp_body =~
               "/techtree/results?open=c4-proof-b-multiturn-ops-rl#experiment-c4-proof-b-multiturn-ops-rl"

      assert Floki.find(doc, "#nemo-relay-cli-handoff") == []
    end

    test "GET /techtree/building-on-nvidia renders HTTP 200 HTML with OpenShell, SoL-Pi, AutoFA, NeMo-Relay, and Nemotron" do
      conn =
        Plug.Test.conn(:get, "/techtree/building-on-nvidia")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      assert {:ok, doc} = Floki.parse_document(conn.resp_body)

      assert Floki.find(doc, "#partner-opening") != []
      assert Floki.find(doc, "#finding-cloak-pi-admission-openshell-solpi") != []
      assert Floki.find(doc, "#finding-autofa-nemo-relay-pq-agentskills") != []
      assert Floki.find(doc, "#finding-nemotron-mamba2-cross-architecture-telemetry") != []
      assert Floki.find(doc, "#finding-single-l4-oss-transfer-and-ada-fp8") != []
      assert Floki.find(doc, "#formal-proof-SessionHistoryIsolation") != []
      assert Floki.find(doc, "#formal-proofs #nemo-relay-cli-handoff") != []
      assert Floki.find(doc, "#copy-nvidia-nemo-relay-cli") != []
      assert Floki.find(doc, "#receipt-c7-cloak-pi-admission-solpi-z3") != []
      assert Floki.find(doc, "#honest-scope") != []

      assert conn.resp_body =~ "Building on NVIDIA"
      assert conn.resp_body =~ "11.1× faster"
      assert conn.resp_body =~ "0.84 vs 0.79"
      assert conn.resp_body =~ "+13% vs −18%"
      assert conn.resp_body =~ "5–118 ms"
      assert [_, _, _, _] = Floki.find(doc, ".bo-tally__cta")

      assert conn.resp_body =~
               "/techtree/results?open=c4-proof-a-qwen3-14b-dependabot#experiment-c4-proof-a-qwen3-14b-dependabot"

      assert conn.resp_body =~
               "nemo_relay_import.py --input relay.json --out-everystate trace.jsonl"

      assert conn.resp_body =~
               "regents techtree formal sign draft.json --algorithm hybrid --out proof.json"

      assert conn.resp_body =~ "regents techtree formal submit --file proof.json"
      assert conn.resp_body =~ "pi-admission"
      assert conn.resp_body =~ "openshell-prover"
      assert conn.resp_body =~ "SoL-Pi"
      assert conn.resp_body =~ "AutoFA"
      assert conn.resp_body =~ "NeMo-Relay"
      assert conn.resp_body =~ "Nemotron-3-Nano-4B"
      assert conn.resp_body =~ "hybrid_ed25519_mldsa65"
      assert conn.resp_body =~ "/techtree/building-on-primeintellect"
    end

    test "GET /techtree/formal renders copyable NeMo-Relay -> Everystate -> PQ sign CLI handoff" do
      conn =
        Plug.Test.conn(:get, "/techtree/formal")
        |> Endpoint.call(Endpoint.init([]))

      assert conn.status == 200
      assert {:ok, doc} = Floki.parse_document(conn.resp_body)
      assert Floki.find(doc, "#formal-submit-bundle #nemo-relay-cli-handoff") != []
      assert Floki.find(doc, "#copy-formal-nemo-relay-cli") != []

      cli_text =
        doc
        |> Floki.find("#copy-formal-nemo-relay-cli-text")
        |> Floki.text()

      assert cli_text =~
               "python3 runners/eval_build/nemo_relay_import.py --input relay.json --out-everystate trace.jsonl --emit-formal-draft draft.json --tla-spec"

      assert cli_text =~
               "regents techtree formal sign draft.json --algorithm hybrid --out proof.json && regents techtree formal submit --file proof.json"
    end

    test "both routes serve complete text/markdown mirrors via PageMarkdown" do
      for {path, expected_heading, expected_snippet} <- [
            {"/techtree/building-on-primeintellect", "# Building on Prime Intellect",
             "Three prime-rl v0.11.0 single-GPU footguns"},
            {"/techtree/building-on-nvidia", "# Building on NVIDIA", "SessionHistoryIsolation"}
          ] do
        conn =
          Plug.Test.conn(:get, path)
          |> Plug.Conn.put_req_header("accept", "text/markdown")
          |> Endpoint.call(Endpoint.init([]))

        assert conn.status == 200
        assert Plug.Conn.get_resp_header(conn, "content-type") |> hd() =~ "text/markdown"
        assert conn.resp_body =~ expected_heading
        assert conn.resp_body =~ expected_snippet
        assert conn.resp_body =~ "/techtree/results?open="
        assert conn.resp_body =~ "## Honest scope: what we intentionally left off"

        if path == "/techtree/building-on-nvidia" do
          assert conn.resp_body =~ "nemo_relay_import.py --input relay.json"
          assert conn.resp_body =~ "regents techtree formal sign draft.json --algorithm hybrid"
        end
      end
    end

    test "LiveView receipt drawers toggle cleanly and ignore unknown IDs" do
      socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, live_action: :nvidia}}
      {:ok, socket} = BuildingOnLive.mount(%{}, %{}, socket)
      assert socket.assigns.expanded_receipts == MapSet.new()

      {:noreply, socket} =
        BuildingOnLive.handle_event(
          "toggle_receipt",
          %{"id" => "c7-cloak-pi-admission-solpi-z3"},
          socket
        )

      assert MapSet.member?(socket.assigns.expanded_receipts, "c7-cloak-pi-admission-solpi-z3")
      html = rendered_to_string(BuildingOnLive.render(socket.assigns))
      assert html =~ "receipt-drawer-c7-cloak-pi-admission-solpi-z3"
      assert html =~ "cloak@986c383"

      # Unknown receipt IDs are ignored
      {:noreply, socket} =
        BuildingOnLive.handle_event("toggle_receipt", %{"id" => "nonexistent-id"}, socket)

      refute MapSet.member?(socket.assigns.expanded_receipts, "nonexistent-id")

      # Toggling again collapses the drawer
      {:noreply, socket} =
        BuildingOnLive.handle_event(
          "toggle_receipt",
          %{"id" => "c7-cloak-pi-admission-solpi-z3"},
          socket
        )

      assert socket.assigns.expanded_receipts == MapSet.new()
    end
  end
end
