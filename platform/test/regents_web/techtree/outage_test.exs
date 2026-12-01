defmodule RegentsWeb.Techtree.OutageTest do
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias RegentsWeb.Techtree.Outage

  test "returns successful reads unchanged inside the ok tuple" do
    for value <- [nil, [], {:error, :not_found}, :database_down] do
      assert Outage.read(fn -> value end) == {:ok, value}
    end
  end

  test "a lost pool connection is an outage and its message is private" do
    error = DBConnection.ConnectionError.exception("test-private-host:5432")
    assert_outage(error, "DBConnection.ConnectionError")
  end

  test "Postgres connection exceptions and shutdowns log only the kind and code" do
    for state <- ~w(08000 08001 08006 08P01 57P01 57P02 57P03) do
      assert_outage(postgres_error(state), "Postgrex.Error #{state}")
    end
  end

  test "a database error wrapped by Ash keeps the same redaction" do
    for {error, kind} <- [
          {postgres_error("57P03"), "Postgrex.Error 57P03"},
          {DBConnection.ConnectionError.exception("test-private-host:5432"),
           "DBConnection.ConnectionError"}
        ] do
      wrapped = Ash.Error.to_error_class(error)
      assert_outage(wrapped, kind)
    end
  end

  test "reraises unrelated SQLSTATEs, including other operator interventions, unchanged" do
    for state <- ~w(57014 57P04 23505 42601) do
      error = postgres_error(state)
      assert assert_raise(Postgrex.Error, fn -> Outage.read(fn -> raise error end) end) == error
    end
  end

  test "malformed connection codes cannot copy query text into the outage log" do
    for state <- ["08test-private-value", "08", "08x\ny"] do
      error = postgres_error(state)

      wrapped = %Ash.Error.Unknown.UnknownError{
        error: "** (Postgrex.Error) FATAL #{state} detail"
      }

      for exception <- [error, wrapped] do
        log =
          capture_log(fn ->
            assert_raise exception.__struct__, fn -> Outage.read(fn -> raise exception end) end
          end)

        refute log =~ "Database read failed"
        refute log =~ "test-private-"
      end
    end
  end

  test "reraises an application error even when its message mentions a connection failure" do
    error = RuntimeError.exception("Postgrex.Error FATAL 08006")

    assert assert_raise(RuntimeError, fn -> Outage.read(fn -> raise error end) end) == error
  end

  test "42501 is an outage only on the read-only venue" do
    previous = Application.get_env(:regents, :read_only)

    on_exit(fn ->
      if is_nil(previous),
        do: Application.delete_env(:regents, :read_only),
        else: Application.put_env(:regents, :read_only, previous)
    end)

    Application.put_env(:regents, :read_only, true)
    assert_outage(postgres_error("42501"), "Postgrex.Error 42501")

    Application.put_env(:regents, :read_only, false)
    error = postgres_error("42501")
    assert assert_raise(Postgrex.Error, fn -> Outage.read(fn -> raise error end) end) == error
  end

  test "handles nil postgres metadata, lowercase class-08 codes, truncated text, and mixed Ash errors" do
    nil_pg = %Postgrex.Error{postgres: nil}
    assert assert_raise(Postgrex.Error, fn -> Outage.read(fn -> raise nil_pg end) end) == nil_pg

    lowercase = postgres_error("08p01")

    assert assert_raise(Postgrex.Error, fn -> Outage.read(fn -> raise lowercase end) end) ==
             lowercase

    truncated = %Ash.Error.Unknown.UnknownError{error: "** (Postgrex.Error) FATAL"}

    assert assert_raise(Ash.Error.Unknown.UnknownError, fn ->
             Outage.read(fn -> raise truncated end)
           end) == truncated

    wrapped_non_outage = Ash.Error.to_error_class(postgres_error("23505"))

    assert assert_raise(Ash.Error.Unknown, fn ->
             Outage.read(fn -> raise wrapped_non_outage end)
           end) == wrapped_non_outage

    mixed = %Ash.Error.Unknown{
      errors: [
        %Ash.Error.Unknown.UnknownError{error: "** (RuntimeError) test-private-unrelated"},
        %Ash.Error.Unknown.UnknownError{
          error: "** (Postgrex.Error) FATAL 57P03 test-private-detail"
        }
      ]
    }

    assert_outage(mixed, "Postgrex.Error 57P03")
  end

  defp postgres_error(state) do
    fields = %{
      severity: "FATAL",
      code: state,
      message: "test-private-server-message",
      detail: "test-private-detail"
    }

    %{Postgrex.Error.exception(postgres: fields) | query: "SELECT 'test-private-query-value'"}
  end

  defp assert_outage(error, kind) do
    {result, log} =
      with_log(
        [colors: [enabled: false], format: "$metadata[$level] $message\n", metadata: :all],
        fn ->
          Outage.read(fn -> raise error end)
        end
      )

    assert result == :database_down
    assert log =~ "[warning] Database read failed; page shows its outage note: #{kind}\n"
    refute log =~ "test-private-"
  end
end
