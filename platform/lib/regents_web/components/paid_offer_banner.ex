defmodule RegentsWeb.Components.PaidOfferBanner do
  @moduledoc "Sponsored offers for product pages, using Patchbay's public offer fields."

  use Phoenix.Component

  alias Regents.Patchbay.Offers.Verifier

  attr :offers, :list, required: true
  attr :id, :string, default: nil
  attr :class, :any, default: nil

  def paid_offer_banner(%{offers: []} = assigns), do: ~H""

  def paid_offer_banner(assigns) do
    ~H"""
    <aside id={@id} class={["rg-paid-offers", @class]} aria-label="Paid offers">
      <ul class="rg-paid-offers__list">
        <li :for={offer <- @offers} class="rg-paid-offers__item">
          <span class="rg-paid-offers__badge">Paid offer</span>
          <strong>{offer[:title] || offer["title"]}</strong>
          <p>{offer[:body] || offer["body"]}</p>
          <div class="rg-paid-offers__actions">
            <a
              :if={Verifier.public_link?(offer[:link] || offer["link"])}
              href={offer[:link] || offer["link"]}
              rel="sponsored noopener noreferrer"
            >Visit advertiser</a>
            <a
              :if={Verifier.public_link?(offer[:manifest_url] || offer["manifest_url"])}
              href={offer[:manifest_url] || offer["manifest_url"]}
              rel="noopener noreferrer"
            >Check campaign manifest</a>
          </div>
        </li>
      </ul>
    </aside>
    """
  end
end
