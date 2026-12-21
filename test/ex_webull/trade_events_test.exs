defmodule ExWebull.TradeEventsTest do
  @moduledoc """
  Transport-selection tests. Cannot be `async: true`: starting either
  connection calls the globally-patched `ExWebull.Transport` functions
  from the GenServer's own process, so the Mimic patches must be
  global (see `ExWebull.TradeEvents.ConnectionStartTest` for the full
  explanation).
  """
  use ExUnit.Case, async: false
  use Mimic

  alias ExWebull.TradeEvents
  alias ExWebull.Transport

  setup :set_mimic_global

  setup do
    previous = Application.get_env(:ex_webull, :config, [])
    on_exit(fn -> Application.put_env(:ex_webull, :config, previous) end)
    :ok
  end

  test "transport/1 defaults to :grpc" do
    assert TradeEvents.transport([]) == :grpc
  end

  test "transport/1 raises on an unknown value" do
    assert_raise ArgumentError, ~r/unknown :transport/, fn ->
      TradeEvents.transport(transport: :mqtt)
    end
  end

  test "start_link/1 defaults to the gRPC transport" do
    test = self()

    stub(Transport, :grpc_connect, fn _target, _opts ->
      send(test, :grpc)
      {:ok, :chan}
    end)

    stub(Transport, :events_subscribe, fn _chan, _req, _opts -> {:ok, []} end)

    {:ok, _conn} =
      TradeEvents.start_link(app_key: "ak", app_secret: "sk", accounts: ["ACC-1"])

    assert_received :grpc
  end

  test "the :transport option selects the SSE transport" do
    test = self()

    stub(Transport, :sse_open, fn _url, _headers, _body ->
      send(test, :sse)
      {:ok, []}
    end)

    {:ok, _conn} =
      TradeEvents.start_link(
        app_key: "ak",
        app_secret: "sk",
        accounts: ["ACC-1"],
        transport: :sse
      )

    assert_received :sse
  end

  test "the :events_transport config selects the SSE transport" do
    Application.put_env(:ex_webull, :config, events_transport: :sse)

    test = self()

    stub(Transport, :sse_open, fn _url, _headers, _body ->
      send(test, :sse)
      {:ok, []}
    end)

    {:ok, _conn} =
      TradeEvents.start_link(app_key: "ak", app_secret: "sk", accounts: ["ACC-1"])

    assert_received :sse
  end

  test "an explicit :transport option wins over the config" do
    Application.put_env(:ex_webull, :config, events_transport: :grpc)

    test = self()

    stub(Transport, :sse_open, fn _url, _headers, _body ->
      send(test, :sse)
      {:ok, []}
    end)

    {:ok, _conn} =
      TradeEvents.start_link(
        app_key: "ak",
        app_secret: "sk",
        accounts: ["ACC-1"],
        transport: :sse
      )

    assert_received :sse
  end
end
