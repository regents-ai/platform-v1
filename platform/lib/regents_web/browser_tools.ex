defmodule RegentsWeb.BrowserTools do
  @moduledoc "The product tool catalog shown in the browser and its discovery guides."

  alias Regents.SiteTools

  def tools("autolaunch") do
    tools = RegentsWeb.Autolaunch.ToolManifest.tools()

    available =
      if Regents.Autolaunch.Prelaunch.read_only?() do
        Enum.reject(
          tools,
          &(&1["authentication"] == "siwa_per_request" and
              &1["effect"] in ["write", "prepare"])
        )
      else
        tools
      end

    {:ok, SiteTools.browser_tools(available)}
  end

  def tools(product), do: SiteTools.tools(product)

  def every_site, do: Enum.map(SiteTools.sites(), &{&1, tools(&1)})
end
