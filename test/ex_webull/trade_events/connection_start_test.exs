defmodule ExWebull.TradeEvents.ConnectionStartTest do
  @moduledoc """
  Exercises `start_link/1` and the stream consumer against a mocked
  `ExWebull.Transport` adapter (which stands in for the giant generated
  `GRPC.Stub` and `ExWebull.Proto.Events.EventService.Stub` modules), so
  no connection is opened.

  Why this module cannot be `async: true`: every test here starts the
  `ExWebull.TradeEvents.Connection` GenServer, and `init/1` opens the
  stream by calling the patched `ExWebull.Transport` functions *from the
  GenServer's own process* (and `terminate/2` calls them again when a
  stream closes). Private Mimic stubs are only visible to the process
  that set them up, so the patches must be installed globally via
  `setup :set_mimic_global` — and global Mimic requires `async: false`.
  Mocking the small adapter instead of the giant generated modules only
  changes what gets patched, not who sees it.

  The one assertion in this suite that does not need the global patches —
  the pure `terminate/2` callback check — lives in the async
  `ExWebull.TradeEvents.ConnectionTest` instead.
  """
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureLog

  alias ExWebull.Proto.Events.SubscribeResponse
  alias ExWebull.TradeEvents.{Connection, Event}
  alias ExWebull.Transport

  setup :set_mimic_global

  @channel :fake_channel

  defp response(payload) do
    %SubscribeResponse{
      eventType: :SubscribeSuccess,
      subscribeType: 1,
      contentType: "application/json",
      payload: payload,
      requestId: "REQ-1",
      timestamp: 1_767_225_600_000
    }
  end

  defp mock_stream(frames) do
    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)
    stub(Transport, :events_subscribe, fn @channel, _req, _opts -> {:ok, frames} end)
  end

  # A stream that never yields, so the consumer stays alive and the
  # connection stays up for the duration of the test.
  defp open_stream, do: Stream.map([1], fn _ -> Process.sleep(:infinity) end)

  # Wraps `frames` in a gate: the consumer blocks before yielding
  # anything until the test process sends `:release_gated_stream`, and
  # announces the block via `{:gated_stream_ready, consumer_pid}`.
  #
  # Without the gate, a one-frame stream can be exhausted (and the
  # connection stopped) before the test gets a chance to
  # `Process.monitor/1` it; a monitor set after the process is already
  # dead reports `:noproc` instead of the real shutdown reason, which
  # made the `assert_receive {:DOWN, ..., :normal}` assertions flaky.
  # With the gate the connection provably cannot exit until the test
  # has monitored it and released the stream. `test_pid` defaults to the
  # caller so streams built in the test process need no argument; build
  # it inside a stub when the stub runs in the connection GenServer.
  defp gated_stream(frames, test_pid \\ self()) do
    Stream.resource(
      fn -> :gate end,
      fn
        :gate ->
          send(test_pid, {:gated_stream_ready, self()})

          receive do
            :release_gated_stream -> :ok
          after
            5_000 -> :ok
          end

          {frames, :exhausted}

        :exhausted ->
          {:halt, nil}
      end,
      fn _ -> :ok end
    )
  end

  defp start(opts \\ []) do
    Connection.start_link(
      Keyword.merge(
        [app_key: "ak", app_secret: "sk", accounts: ["ACC-1"], subscribers: [self()]],
        opts
      )
    )
  end

  test "start_link/1 opens the stream and fans out each frame" do
    mock_stream(gated_stream([{:ok, response(~s({"orderId":"ORD-1"}))}]))

    {:ok, conn} = start()

    # Wait until the consumer is blocked on the gate and monitor the
    # connection before releasing the stream, so the DOWN below always
    # carries the real shutdown reason (:normal) instead of :noproc.
    assert_receive {:gated_stream_ready, consumer}
    ref = Process.monitor(conn)
    send(consumer, :release_gated_stream)

    assert_receive {:webull_trade_event,
                    %Event{event_type: :SubscribeSuccess, payload: %{"orderId" => "ORD-1"}}}

    # The consumer signals normal closure once the stream is exhausted,
    # which stops the connection.
    assert_receive {:DOWN, ^ref, :process, ^conn, :normal}, 1_000
  end

  test "start_link/1 passes the subscribed accounts and subscribe type through" do
    test = self()

    stub(Transport, :grpc_connect, fn target, _opts ->
      send(test, {:target, target})
      {:ok, @channel}
    end)

    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)

    stub(Transport, :events_subscribe, fn @channel, req, opts ->
      send(test, {:request, req, opts})
      {:ok, []}
    end)

    {:ok, _conn} = start(accounts: ["ACC-1", "ACC-2"], subscribe_type: 1)

    assert_receive {:target, "events-api.webull.com:443"}
    assert_receive {:request, req, opts}
    assert req.accounts == ["ACC-1", "ACC-2"]
    assert req.subscribeType == 1

    # The RPC is signed the same way HTTP requests are.
    metadata = opts[:metadata]
    assert metadata["x-app-key"] == "ak"
    assert metadata["x-signature"] != ""
    assert metadata["x-signature-algorithm"] == "HMAC-SHA1"
  end

  test "start_link/1 subscribes to trade events by default" do
    test = self()

    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)

    stub(Transport, :events_subscribe, fn @channel, req, _opts ->
      send(test, {:request, req})
      {:ok, []}
    end)

    {:ok, _conn} = start()

    assert_receive {:request, req}
    assert req.subscribeType == 1
  end

  test "start_link/1 subscribes to position events with :position or 2" do
    test = self()

    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)

    stub(Transport, :events_subscribe, fn @channel, req, _opts ->
      send(test, {:request, req})
      {:ok, []}
    end)

    {:ok, _conn} = start(subscribe_type: :position)

    assert_receive {:request, req}
    assert req.subscribeType == 2

    {:ok, _conn} = start(subscribe_type: 2)

    assert_receive {:request, req}
    assert req.subscribeType == 2
  end

  # The moduledoc explains why this suite is global-Mimic/`async: false`;
  # this particular test would not even need the stubs (the invalid type
  # stops `init/1` before the stream opens), but the global setup still
  # applies file-wide.
  test "start_link/1 rejects an unknown :subscribe_type" do
    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)
    stub(Transport, :events_subscribe, fn @channel, _req, _opts -> {:ok, []} end)

    assert {:error, {:invalid_subscribe_type, :bogus}} = start(subscribe_type: :bogus)
  end

  test "start_link/1 honours host and port overrides" do
    test = self()

    stub(Transport, :grpc_connect, fn target, _opts ->
      send(test, {:target, target})
      {:ok, @channel}
    end)

    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)
    stub(Transport, :events_subscribe, fn @channel, _req, _opts -> {:ok, []} end)

    {:ok, _conn} = start(host: "events.example.test", port: 9443)
    assert_receive {:target, "events.example.test:9443"}
  end

  test "start_link/1 stops when the channel cannot be opened" do
    stub(Transport, :grpc_connect, fn _target, _opts -> {:error, :econnrefused} end)
    Process.flag(:trap_exit, true)

    assert {:error, {:trade_events_connect_failed, :econnrefused}} = start()
  end

  test "start_link/1 stops when the subscribe RPC is rejected" do
    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)
    stub(Transport, :events_subscribe, fn @channel, _req, _opts -> {:error, :unauthenticated} end)
    Process.flag(:trap_exit, true)

    assert {:error, {:trade_events_connect_failed, :unauthenticated}} = start()
  end

  test "an error frame closes the stream" do
    mock_stream(gated_stream([{:error, :stream_reset}]))

    log =
      capture_log(fn ->
        {:ok, conn} = start()
        assert_receive {:gated_stream_ready, consumer}
        ref = Process.monitor(conn)
        send(consumer, :release_gated_stream)
        assert_receive {:DOWN, ^ref, :process, ^conn, :normal}, 1_000
      end)

    assert log =~ "stream closed"
  end

  test "a raising stream is reported as a closure rather than crashing" do
    stub(Transport, :grpc_connect, fn _target, _opts -> {:ok, @channel} end)
    stub(Transport, :grpc_disconnect, fn @channel -> {:ok, @channel} end)

    test_pid = self()

    stub(Transport, :events_subscribe, fn @channel, _req, _opts ->
      # The stub body runs inside the connection GenServer, so the test
      # pid is captured here rather than evaluated via `self()` there.
      {:ok, Stream.map(gated_stream([1], test_pid), fn _ -> throw(:boom) end)}
    end)

    log =
      capture_log(fn ->
        {:ok, conn} = start()
        assert_receive {:gated_stream_ready, consumer}
        ref = Process.monitor(conn)
        send(consumer, :release_gated_stream)
        assert_receive {:DOWN, ^ref, :process, ^conn, :normal}, 1_000
      end)

    assert log =~ "stream closed"
  end

  test "add_subscriber/2, remove_subscriber/2 and a registered name" do
    mock_stream(open_stream())
    name = :"trade_events_#{System.unique_integer([:positive])}"

    {:ok, conn} = start(name: name, subscribers: [])
    assert :ok = Connection.add_subscriber(name)
    assert :ok = Connection.remove_subscriber(name)

    Process.unlink(conn)
    Connection.stop(name)
  end
end
