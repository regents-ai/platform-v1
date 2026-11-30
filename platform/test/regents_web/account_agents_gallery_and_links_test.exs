defmodule RegentsWeb.AccountAgentsGalleryAndLinksTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Regents.Keyfleet.{Activation, Seasons}
  alias RegentsWeb.Account.AgentsPanel
  alias RegentsWeb.Components.KeyfleetActivationBanner
  alias RegentsWeb.PageMissLog

  @endpoint RegentsWeb.Endpoint

  describe "/account/agents paired gallery and schedule section ordering" do
    test "AgentsPanel renders paired agents as a gallery before the visible schedule section" do
      now = ~U[2026-11-30 16:00:00Z]
      pic_at = ~U[2026-11-29 12:00:00.000000Z]

      agents = [
        %{
          id: "00000000-0000-4000-8000-000000000001",
          name: "Card Check",
          harness: :claude,
          wallet: "0x00000000000000000000000000000000000000a1",
          human_id: nil,
          same_person_agent_count: 0,
          paired_at: now,
          last_contact_at: now,
          picture_updated_at: pic_at
        },
        %{
          id: "00000000-0000-4000-8000-000000000002",
          name: "Contessa",
          harness: :chatgpt,
          wallet: "0x00000000000000000000000000000000000000b2",
          human_id: nil,
          same_person_agent_count: 0,
          paired_at: now,
          last_contact_at: now,
          picture_updated_at: nil
        },
        %{
          id: "00000000-0000-4000-8000-000000000003",
          name: "Contessa",
          harness: :claude_code,
          wallet: "0x00000000000000000000000000000000000000c3",
          human_id: nil,
          same_person_agent_count: 0,
          paired_at: now,
          last_contact_at: now,
          picture_updated_at: nil
        }
      ]

      schedule = [
        %{
          fleet_id: "fleet_tech_classic",
          wallet: "0x00000000000000000000000000000000000000a1",
          name: "Card Check",
          harness: :claude,
          status: "Hasn’t checked in",
          light: "off",
          paused?: false
        },
        %{
          fleet_id: "fleet_tech_classic",
          wallet: "0x00000000000000000000000000000000000000b2",
          name: "Contessa",
          harness: :chatgpt,
          status: "Paused",
          light: "paused",
          paused?: true
        },
        %{
          fleet_id: "fleet_tech_classic",
          wallet: "0x00000000000000000000000000000000000000c3",
          name: "Contessa",
          harness: :claude_code,
          status: "No scheduled check-ins",
          light: "off",
          paused?: false
        }
      ]

      schedule_by_wallet =
        Map.new(schedule, &{&1.wallet, %{status: &1.status, light: &1.light}})

      html =
        render_component(&AgentsPanel.render/1, %{
          id: "account-agents",
          myself: %Phoenix.LiveComponent.CID{cid: 1},
          account: %{id: 90, privy_user_id: "did:privy:test"},
          lease: nil,
          agents: agents,
          site: %{},
          detail: nil,
          notice: nil,
          name_error: nil,
          now: now,
          keyfleet_activation: Activation.empty_status(),
          keyfleet_schedule: schedule,
          schedule_by_wallet: schedule_by_wallet
        })

      assert html =~ "account-agents__gallery"
      assert html =~ "account-agent-card"
      assert html =~ "/agents/0x00000000000000000000000000000000000000a1/picture?v="
      assert html =~ "3 agents"
      assert html =~ "1 paused · 2 unscheduled"
      assert html =~ RegentFormat.short_address("0x00000000000000000000000000000000000000b2")
      assert html =~ RegentFormat.short_address("0x00000000000000000000000000000000000000c3")

      {gallery_pos, _} = :binary.match(html, "class=\"account-agents__gallery\"")
      {schedule_pos, _} = :binary.match(html, "id=\"account-agents-schedule\"")
      assert gallery_pos < schedule_pos
    end

    test "AgentsPanel still renders a visible Schedule section below the gallery when no agents need attention" do
      now = ~U[2026-11-30 16:00:00Z]

      html =
        render_component(&AgentsPanel.render/1, %{
          id: "account-agents",
          myself: %Phoenix.LiveComponent.CID{cid: 1},
          account: %{id: 90, privy_user_id: "did:privy:test"},
          lease: nil,
          agents: [],
          site: %{},
          detail: nil,
          notice: nil,
          name_error: nil,
          now: now,
          keyfleet_activation: Activation.empty_status(),
          keyfleet_schedule: [],
          schedule_by_wallet: %{}
        })

      assert html =~ "id=\"account-agents-schedule\""
      assert html =~ "Schedule"
      assert html =~ "Scheduling guide"

      {empty_pos, _} = :binary.match(html, "No agents paired yet.")
      {schedule_pos, _} = :binary.match(html, "id=\"account-agents-schedule\"")
      assert empty_pos < schedule_pos
    end

    test "agents_schedule_overview/1 renders active fleet schedules below the gallery" do
      activation = %{
        Activation.empty_status()
        | keys_count: 2,
          active_scheduled_agents_count: 1,
          fleets: [
            %{
              fleet_id: "fleet_tech_classic",
              fleet_name: "Classic #1",
              fleet_path: "/keyfleet/classic/1",
              agents: [
                %{
                  wallet: "0x00000000000000000000000000000000000000aa",
                  name: "Sol",
                  status_label: "Checking in",
                  light: "on"
                }
              ]
            }
          ]
      }

      html =
        render_component(&KeyfleetActivationBanner.agents_schedule_overview/1, %{
          id: "account-agents-schedule",
          activation: activation,
          has_agents: true
        })

      assert html =~ "Automated check-ins are active"
      assert html =~ "Sol"
      assert html =~ "/keyfleet/classic/1"
      assert html =~ "Classic #1"
    end
  end

  describe "Keyfleet Seasons optional horizon code interface guard" do
    test "SeasonPanel and AgentTools.Seasons.Answer pass explicit horizon before opts" do
      # Passing opts directly into arity-2 upcoming_season/2 or running_season/2
      # binds the keyword list to `{:optional, :horizon}` and returns Invalid.
      # Passing `"3h"` explicitly before opts must not fail horizon validation.
      panel_src = File.read!("lib/regents_web/keyfleet/live/season_panel.ex")
      assert panel_src =~ ~s[Seasons.upcoming_season!(fleet_id, "3h", opts)]
      refute panel_src =~ "Seasons.upcoming_season!(fleet_id, opts)"

      answer_src = File.read!("lib/regents_web/keyfleet/agent_tools/seasons/answer.ex")
      assert answer_src =~ ~s|horizon = Seasons.normalize_horizon(params["horizon"])|
      assert answer_src =~ ~s[Seasons.running_season(fleet_id, horizon, actor: actor]
      assert answer_src =~ ~s[Seasons.upcoming_season(fleet_id, horizon, actor: actor]
      assert Seasons.normalize_horizon(nil) == "3h"
      refute answer_src =~ "Seasons.running_season(fleet_id, actor:"

      # Verify Seasons.normalize_horizon accepts canonical horizons
      assert Seasons.normalize_horizon("3h") == "3h"
      assert Seasons.normalize_horizon("24h") == "24h"
      assert Seasons.normalize_horizon("7d") == "7d"
    end
  end

  describe "PageMissLog source and destination tracking" do
    setup do
      if :ets.whereis(:regents_page_miss_log) == :undefined do
        start_supervised!({PageMissLog, flush_interval_ms: 0})
      end

      PageMissLog.reset()
      :ok
    end

    test "logs same-origin broken links at warning with sanitized paths and aggregates source/destination" do
      conn =
        Plug.Test.conn(:get, "/keyfleet/classic/1?token=secret")
        |> Map.put(:host, "regents.sh")
        |> Map.put(:status, 400)
        |> Plug.Conn.put_req_header("referer", "https://regents.sh/account/agents?tab=all")

      log =
        capture_log([level: :warning], fn ->
          assert :ok = PageMissLog.record(conn, "/keyfleet/classic/1")
        end)

      assert log =~ "page_miss status=400"
      assert log =~ "source=/account/agents"
      assert log =~ "destination=/keyfleet/classic/1"
      refute log =~ "secret"
      refute log =~ "tab=all"

      snap = PageMissLog.snapshot()
      assert snap.total == 1
      assert snap.internal_total == 1
      assert [%{source: "/account/agents", destination: "/keyfleet/classic/1", status: 400, count: 1}] =
               snap.internal_pairs
    end

    test "aggregates direct unmatched 404s silently without per-hit warning spam and formats hourly summary" do
      direct_conn =
        Plug.Test.conn(:get, "/missing/path")
        |> Map.put(:host, "regents.sh")
        |> Map.put(:status, 404)

      external_conn =
        Plug.Test.conn(:get, "/docs/old-slug")
        |> Map.put(:host, "regents.sh")
        |> Map.put(:status, 404)
        |> Plug.Conn.put_req_header("referer", "https://google.com/search?q=private")

      log =
        capture_log([level: :warning], fn ->
          PageMissLog.record(direct_conn, "unmatched")
          PageMissLog.record(direct_conn, "unmatched")
          PageMissLog.record(external_conn, "/docs/:page")
        end)

      assert log == ""

      snap = PageMissLog.snapshot()
      assert snap.total == 3
      assert snap.internal_total == 0

      summary = PageMissLog.format_summary(snap)
      assert summary =~ "page_miss_summary total=3 internal=0"
      assert summary =~ "/missing/path(404)x2"
      assert summary =~ "/docs/old-slug(404)x1"
      assert summary =~ "external:google.comx1"
      refute summary =~ "private"
    end
  end
end
