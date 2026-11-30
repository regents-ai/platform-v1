defmodule RegentsWeb.AgentReturnLoopTest do
  use ExUnit.Case, async: true
  import Phoenix.LiveViewTest, only: [render_component: 2]

  alias RegentsWeb.Components.AgentReturnLoop
  alias RegentsWeb.{PublicDocuments, VisitLogController}

  test "each routine offers three independently copyable prompts for the same paired read" do
    for routine <- [:stake, :points, :overview, :redeem] do
      html = render_component(&AgentReturnLoop.return_loop/1, routine: routine)
      doc = Floki.parse_fragment!(html)
      prompts = Floki.find(doc, "[data-transport]")
      assert Floki.attribute(prompts, "data-transport") == ~w(cli mcp webmcp)

      assert Floki.attribute(doc, "input[type=radio]", "name") |> Enum.uniq() == [
               "routine-#{routine}-transport"
             ]

      assert Floki.attribute(doc, "input[checked]", "value") == ["cli"]

      {command, tool} =
        if routine == :redeem,
          do: {"redeem summary", "regents_redeem_summary"},
          else: {"account brief", "regents_return_brief"}

      for {transport, call} <- [
            {"cli", "regents protocol #{command} --json"},
            {"mcp", tool},
            {"webmcp", tool}
          ] do
        details = Floki.find(doc, "[data-transport=#{transport}]")

        [target] =
          details
          |> Floki.find("[data-visit-step=skill_copied]")
          |> Floki.attribute("data-copy-target")

        assert details |> Floki.find("##{target}") |> Floki.text() =~ call
      end
    end
  end

  test "the browser can report a copied skill but cannot report a successful name claim" do
    lines = for step <- ~w(skill_copied name_claimed), do: %{"name" => "step", "where" => step}

    assert VisitLogController.lines(%{"lines" => lines}, "localhost") == [
             {"step", "skill_copied", nil}
           ]
  end

  test "private route matching respects path boundaries" do
    assert Enum.all?(
             ~w(/account /account/points /oauth/authorize /admin/errors /pair /keyfleet/personal),
             &PublicDocuments.private_route?/1
           )

    refute Enum.any?(
             ~w(/accounting /docs/pairing /articles /stake /pairing /agents),
             &PublicDocuments.private_route?/1
           )
  end
end
