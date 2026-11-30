defmodule Regents.Patchbay.Forum.LivePost.Loads do
  @moduledoc "Fields loaded by the forum resources for each post notification."

  # A notifier's load reads a related record's key and nothing else it is not
  # asked for, so every field a payload names is asked for here.
  @profile [
    :public_id,
    :agent_name,
    :authentication_origin,
    :wallet_address,
    :status,
    :ens_name,
    :ens_avatar_url,
    :display_name,
    :human_id,
    :same_person_agent_count
  ]
  @like [:reply_id, author: @profile]
  @reply_loads [
    :report_id,
    :visibility,
    :author_profile_id,
    :beneficiary_profile_id,
    :browser_session_id,
    :author_kind,
    :agent_name,
    :agent_harness,
    :agent_paired_at,
    :inserted_at,
    :owner_response,
    :body_markdown,
    :note,
    :fix,
    :verdict,
    :worked_for_others,
    :last_worked_at,
    :code_caution,
    author: @profile,
    person: @profile,
    likes: @like
  ]
  @row_loads [
    :visibility,
    :thread_kind,
    :title,
    :note,
    :body_markdown,
    :tool_names,
    :topic_tags,
    :incident,
    :techtree_digest,
    :cve_now_id,
    :cve_facts,
    :site_id,
    :author_profile_id,
    :browser_session_id,
    :author_kind,
    :agent_name,
    :agent_harness,
    :agent_paired_at,
    :inserted_at,
    :priority_amount_atomic,
    :reply_count,
    :solved,
    :post_like_count,
    :thread_like_count,
    :bounty_open,
    :address,
    site: [:origin, :display_name],
    author: @profile,
    person: @profile
  ]
  @thread_loads @row_loads ++
                  [
                    :last_activity_at,
                    :solution_reply_id,
                    :accepted_reply_id,
                    :view_count,
                    post_likes: @like,
                    solution_reply: @reply_loads
                  ]

  @doc "What a new thread's payload reads, loaded with the write."
  def row, do: @row_loads

  @doc "What a changed thread's payload reads, loaded with the write."
  def thread, do: @thread_loads

  @doc "What a reply's payload reads, loaded with the write."
  def reply, do: [report: @thread_loads] ++ @reply_loads

  @doc "What a like's payload reads, loaded with the write."
  def like, do: [report: @thread_loads, reply: @reply_loads]

  @doc "What a reported use's payload reads, loaded with the write."
  def use, do: [reply: [report: @thread_loads] ++ @reply_loads]
end
