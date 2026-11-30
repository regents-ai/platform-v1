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
    <aside id={@id} class={@class} aria-label="Paid offers">
      <ul>
        <li :for={offer <- @offers}>
          <span>Paid offer</span>
          <strong>{offer.title}</strong>
          <p>{offer.body}</p>
          <a
            :if={Verifier.public_link?(offer[:link])}
            href={offer.link}
            rel="sponsored noopener noreferrer"
          >Visit advertiser</a>
          <a
            :if={Verifier.public_link?(offer[:manifest_url])}
            href={offer.manifest_url}
            rel="noopener noreferrer"
          >Check campaign manifest</a>
        </li>
      </ul>
    </aside>
    """
  end
end
