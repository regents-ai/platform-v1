defmodule Regents.Patchbay.Forum.Validations.LikedReplyOnThread do
  @moduledoc """
  A like on a reply must name a published reply on the thread the like names,
  so a like can never be counted on one thread for a post on another.
  """

  use Ash.Resource.Validation

  alias Regents.Patchbay.Forum

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :reply_id) do
      nil -> :ok
      reply_id -> on_thread(reply_id, Ash.Changeset.get_attribute(changeset, :report_id))
    end
  end

  # Lock the reply row FOR SHARE inside the like's transaction so a concurrent
  # hide or delete cannot commit between checking `visibility: :published` and
  # inserting the like under PostgreSQL READ COMMITTED.
  defp on_thread(reply_id, report_id) do
    case Forum.get_reply(reply_id, query: [lock: "FOR SHARE"]) do
      {:ok, %{report_id: ^report_id, visibility: :published}} -> :ok
      _other -> {:error, field: :reply_id, message: "is not a reply on this thread"}
    end
  end

  @impl true
  def describe(_opts), do: [message: "is not a reply on this thread", vars: []]
end
