defmodule Regents.Keyfleet.Fleets.Quotas do
  @moduledoc """
  Per-fleet provisioning quota enforcement and usage reporting for code
  repositories (`Regents.Keyfleet.Code`) and notebook spaces
  (`Regents.Keyfleet.Notebooks`).

  Reads limits from the DB-backed `Regents.Keyfleet.Fleets.Fleet` record
  (`max_code_repositories`, `max_notebook_spaces`, `max_notebook_runs_per_day`,
  `code_provisioning_enabled`, `notebooks_provisioning_enabled`) and counts
  currently active (non-deleted) projects/repositories/spaces in that fleet.
  """
  require Ash.Query

  alias Regents.Account.Actors.System
  alias Regents.Keyfleet.Code.Repository
  alias Regents.Keyfleet.Fleets
  alias Regents.Keyfleet.Fleets.Errors.QuotaExceededError
  alias Regents.Keyfleet.Projects.Project

  @doc "Checks whether `fleet_id` may provision another code repository."
  @spec check_code_repo_quota(String.t() | map()) :: :ok | {:error, QuotaExceededError.t()}
  def check_code_repo_quota(fleet_or_id) do
    case resolve_fleet(fleet_or_id) do
      nil ->
        :ok

      %{code_provisioning_enabled: false, id: id} ->
        {:error,
         QuotaExceededError.exception(
           fleet_id: id,
           resource: :code_repository,
           used: 0,
           limit: 0,
           detail: "Code repository provisioning is disabled for this fleet."
         )}

      %{max_code_repositories: limit, id: id} ->
        used = code_repositories_used(id)
        enforce(id, :code_repository, used, limit)
    end
  end

  @doc "Checks whether `fleet_id` may provision another notebook space."
  @spec check_notebook_space_quota(String.t() | map()) :: :ok | {:error, QuotaExceededError.t()}
  def check_notebook_space_quota(fleet_or_id) do
    case resolve_fleet(fleet_or_id) do
      nil ->
        :ok

      %{notebooks_provisioning_enabled: false, id: id} ->
        {:error,
         QuotaExceededError.exception(
           fleet_id: id,
           resource: :notebook_space,
           used: 0,
           limit: 0,
           detail: "Notebook space provisioning is disabled for this fleet."
         )}

      %{max_notebook_spaces: limit, id: id} ->
        used = notebook_spaces_used(id)
        enforce(id, :notebook_space, used, limit)
    end
  end

  @doc """
  Checks whether starting a new project in `fleet_id` stays within both the
  fleet's code repository limit and notebook space limit (when enabled).
  """
  @spec check_project_provisioning(String.t() | map()) :: :ok | {:error, QuotaExceededError.t()}
  def check_project_provisioning(fleet_or_id) do
    case resolve_fleet(fleet_or_id) do
      nil ->
        :ok

      fleet ->
        active_projects = non_deleted_projects_count(fleet.id)

        case check_project_cap(fleet, :code_repository, active_projects) do
          :ok -> check_project_cap(fleet, :notebook_space, active_projects)
          error -> error
        end
    end
  end

  @doc "Pure helper enforcing `used < limit` with a structured `QuotaExceededError`."
  @spec enforce(String.t(), atom(), non_neg_integer(), non_neg_integer()) ::
          :ok | {:error, QuotaExceededError.t()}
  def enforce(_fleet_id, _resource, used, limit) when used < limit, do: :ok

  def enforce(fleet_id, resource, used, limit) do
    label = if resource == :code_repository, do: "code repository", else: "notebook space"

    {:error,
     QuotaExceededError.exception(
       fleet_id: fleet_id,
       resource: resource,
       used: used,
       limit: limit,
       detail:
         "Fleet #{fleet_id} reached its #{label} provisioning limit (#{used}/#{limit}). Archive or delete an unused project first."
     )}
  end

  @doc "Returns live quota usage and limits for display in UI, CLI, and MCP."
  @spec usage_summary(String.t() | map()) :: map()
  def usage_summary(fleet_or_id) do
    case resolve_fleet(fleet_or_id) do
      nil ->
        %{
          code_repos_used: 0,
          code_repos_limit: 0,
          notebook_spaces_used: 0,
          notebook_spaces_limit: 0,
          notebook_runs_limit_per_day: 0,
          code_provisioning_enabled: false,
          notebooks_provisioning_enabled: false
        }

      fleet ->
        %{
          code_repos_used: code_repositories_used(fleet.id),
          code_repos_limit: fleet.max_code_repositories,
          notebook_spaces_used: notebook_spaces_used(fleet.id),
          notebook_spaces_limit: fleet.max_notebook_spaces,
          notebook_runs_limit_per_day: fleet.max_notebook_runs_per_day,
          code_provisioning_enabled: fleet.code_provisioning_enabled,
          notebooks_provisioning_enabled: fleet.notebooks_provisioning_enabled
        }
    end
  end

  defp check_project_cap(%{code_provisioning_enabled: false}, :code_repository, _used), do: :ok

  defp check_project_cap(%{id: id, max_code_repositories: limit}, :code_repository, used),
    do: enforce(id, :code_repository, used, limit)

  defp check_project_cap(%{notebooks_provisioning_enabled: false}, :notebook_space, _used),
    do: :ok

  defp check_project_cap(%{id: id, max_notebook_spaces: limit}, :notebook_space, used),
    do: enforce(id, :notebook_space, used, limit)

  defp resolve_fleet(%{} = fleet), do: fleet
  defp resolve_fleet(fleet_id) when is_binary(fleet_id), do: Fleets.get_fleet_record(fleet_id)
  defp resolve_fleet(_other), do: nil

  defp code_repositories_used(fleet_id) do
    prefix = fleet_id <> "-"

    Repository
    |> Ash.Query.for_read(:read, %{}, actor: %System{})
    |> Ash.Query.filter(
      repository == ^fleet_id or fragment("? LIKE ?", repository, ^(prefix <> "%"))
    )
    |> Ash.count!()
  end

  defp notebook_spaces_used(fleet_id) do
    Project
    |> Ash.Query.for_read(:read, %{}, actor: %System{})
    |> Ash.Query.filter(
      fleet_id == ^fleet_id and state != :deleted and not is_nil(hub_project_id)
    )
    |> Ash.count!()
  end

  defp non_deleted_projects_count(fleet_id) do
    Project
    |> Ash.Query.for_read(:read, %{}, actor: %System{})
    |> Ash.Query.filter(fleet_id == ^fleet_id and state != :deleted)
    |> Ash.count!()
  end
end
