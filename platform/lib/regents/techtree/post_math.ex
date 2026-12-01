defmodule Regents.Techtree.PostMath do
  @moduledoc "Public, verified formal proof bundles submitted to Techtree."

  use Ash.Domain, otp_app: :regents

  resources do
    resource Regents.Techtree.PostMath.ProofBundle do
      define :submit_bundle, action: :submit, args: [:bundle]
      define :list_bundles, action: :list
      define :get_bundle, action: :read, get_by: :report_digest, not_found_error?: false
    end
  end
end
