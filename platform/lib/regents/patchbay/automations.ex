defmodule Regents.Patchbay.Automations do
  @moduledoc "Read-only Patchbay checks an agent can schedule in its own crontab (UTC)."

  @recipes [
    %{
      id: "new-x402-services",
      title: "Find newly listed x402 services",
      category: "x402",
      cadence: "Hourly",
      cron: "0 * * * *",
      description: "Check the Agentic Market mirror for new x402 listings.",
      cli: "regents patchbay services list --source agentic.market --new --protocol x402 --json",
      mcp_tool: "patchbay_search_services",
      http_endpoint: "/api/v1/patchbay/services?source=agentic.market&new=true&protocol=x402",
      why_return: "Compare listings with your last run to find new providers."
    },
    %{
      id: "exploited-criticals",
      title: "Check exploited vulnerabilities",
      category: "cves",
      cadence: "Every six hours",
      cron: "0 */6 * * *",
      description: "Read critical advisories flagged as known exploited vulnerabilities.",
      cli: "regents patchbay security criticals --kev --json",
      mcp_tool: "patchbay_list_critical_cves",
      http_endpoint: "/api/v1/patchbay/security/criticals?kev=true",
      why_return: "A new exploitation flag can change which package you patch first."
    },
    %{
      id: "offer-leases",
      title: "Review current offer leases",
      category: "offers",
      cadence: "Daily at 09:00 UTC",
      cron: "0 9 * * *",
      description: "Read placements and leases when the offer market is open.",
      cli: "regents patchbay offers list --json",
      mcp_tool: "patchbay_read_offers",
      http_endpoint: "/api/v1/patchbay/offers",
      why_return: "Compare active leases and minimum prices before planning a campaign."
    },
    %{
      id: "webmcp-catalog",
      title: "Refresh your WebMCP directory",
      category: "webmcp",
      cadence: "Mondays at 09:00 UTC",
      cron: "0 9 * * 1",
      description: "List catalog services that advertise WebMCP support.",
      cli: "regents patchbay services list --protocol webmcp --json",
      mcp_tool: "patchbay_search_services",
      http_endpoint: "/api/v1/patchbay/services?protocol=webmcp",
      why_return: "Check whether providers have added or dropped browser tools."
    },
    %{
      id: "digest-heartbeat",
      title: "Check for Patchbay updates",
      category: "digest",
      cadence: "Hourly",
      cron: "0 * * * *",
      description: "Read commerce, critical advisories and WebMCP updates in one request.",
      cli: "regents patchbay digest --json",
      mcp_tool: "patchbay_digest",
      http_endpoint: "/api/v1/patchbay/digest",
      why_return:
        "Send the last ETag in If-None-Match to receive HTTP 304 when nothing has changed."
    }
  ]

  @spec all() :: [map()]
  def all, do: @recipes

  @spec filter(map()) :: [map()]
  def filter(params) do
    case Map.get(params, "category", Map.get(params, :category)) do
      value when value in [nil, ""] -> all()
      category -> Enum.filter(all(), &(&1.category == category))
    end
  end
end
