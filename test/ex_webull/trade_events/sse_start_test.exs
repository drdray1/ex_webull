defmodule ExWebull.TradeEvents.SSEStartTest do
  @moduledoc """
  Exercises `start_link/1` and the stream consumer against a mocked
  `ExWebull.Transport` adapter, so no connection is opened.

  Why this module cannot be `async: true`: every test here starts the
  `ExWebull.TradeEvents.SSE` GenServer, and `init/1` opens the stream
  by calling the patched `ExWebull.Transport.sse_open/3` *from the
  GenServer's own process*. Private Mimic stubs are only visible to
  the process that set them up, so the patches must be installed
  globally via `setup :set_mimic_global` — and global Mimic requires
  `async: false`. (Same reason as `ExWebull.TradeEvents.ConnectionStartTest`.)
  The pure-callback checks live in the async `SSETest` instead.
  """
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureLog

  alias ExWebull.TradeEvents.{Event, SSE}
  alias ExWebull.Transport

  setup :set_mimic_global

  # A stream that never yields, so the consumer stays alive and the
  # connection stays up for the duration of the test.
  defp open_stream, do: Stream.map([1], fn _ -> Process.sleep(:infinity) end)

  defp frame_data(overrides \\ %{}) do
    Map.merge(
      %{
        "eventType" => "subscribeSuccess",
        "subscribeType" => 1,
        "contentType" => "application/json",
        "payload" => ~s({"orderId":"ORD-1"}),
        "requestId" => "REQ-1",
        "timestamp" => 1_767_225_600_000
      },
      overrides
    )
    |> Jason.encode!()
  end

  defp start(opts \\ []) do
    SSE.start_link(
      Keyword.merge(
        [app_key: "ak", app_secret: "sk", accounts: ["ACC-1"], subscribers: [self()]],
        opts
      )
    )
  end

  defp stop(conn) do
    Process.unlink(conn)
    SSE.stop(conn)
  end

  test "start_link/1 sends the signed subscribe request with the required headers" do
    test = self()

    stub(Transport, :sse_open, fn url, headers, body ->
      send(test, {:request, url, headers, body})
      {:ok, open_stream()}
    end)

    {:ok, conn} = start()

    assert_receive {:request, url, headers, body}

    assert url == "https://events-api.webull.com/subscribe/sse"

    header_map = Map.new(headers)
    # Required — the stream does not start without it.
    assert header_map["accept"] == "text/event-stream"
    assert header_map["content-type"] == "application/json"

    # Same signed-header scheme as the gRPC Subscribe RPC.
    assert header_map["x-app-key"] == "ak"
    assert header_map["x-signature"] != ""
    assert header_map["x-signature-algorithm"] == "HMAC-SHA1"
    assert header_map["x-timestamp"] != ""

    # A generated UUID v4 per request.
    assert header_map["x-request-id"] =~
             ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

    {:ok, decoded} = Jason.decode(body)
    assert decoded["subscribeType"] == 1
    assert decoded["accounts"] == ["ACC-1"]
    assert is_integer(decoded["timestamp"])

    stop(conn)
  end

  test "the x-request-id header is generated per request" do
    ids =
      for _ <- 1..2 do
        test = self()

        stub(Transport, :sse_open, fn _url, headers, _body ->
          send(test, {:request_id, Map.new(headers)["x-request-id"]})
          {:ok, open_stream()}
        end)

        {:ok, conn} = start()
        assert_receive {:request_id, id}
        stop(conn)
        id
      end

    [first, second] = ids
    refute first == second
  end

  test "start_link/1 passes accounts, subscribe type and url through" do
    test = self()

    stub(Transport, :sse_open, fn url, _headers, body ->
      send(test, {:request, url, body})
      {:ok, open_stream()}
    end)

    {:ok, conn} =
      start(
        accounts: ["ACC-1", "ACC-2"],
        subscribe_type: 2,
        url: "https://events-api.sandbox.webull.com/subscribe/sse"
      )

    assert_receive {:request, url, body}
    assert url == "https://events-api.sandbox.webull.com/subscribe/sse"

    {:ok, decoded} = Jason.decode(body)
    assert decoded["subscribeType"] == 2
    assert decoded["accounts"] == ["ACC-1", "ACC-2"]

    stop(conn)
  end

  test "start_link/1 fans out each frame as it arrives" do
    stub(Transport, :sse_open, fn _url, _headers, _body ->
      frame = {:ok, %{id: "1", event: "message", data: frame_data()}}
      {:ok, Stream.concat([[frame], open_stream()])}
    end)

    {:ok, conn} = start()

    assert_receive {:webull_trade_event, %Event{payload: %{"orderId" => "ORD-1"}}}

    stop(conn)
  end

  test "start_link/1 stops when the channel cannot be opened" do
    stub(Transport, :sse_open, fn _url, _headers, _body -> {:error, :econnrefused} end)
    Process.flag(:trap_exit, true)

    assert {:error, {:trade_events_connect_failed, :econnrefused}} = start()
  end

  test "an error element closes the stream" do
    stub(Transport, :sse_open, fn _url, _headers, _body -> {:ok, [{:error, :stream_reset}]} end)

    log =
      capture_log(fn ->
        {:ok, conn} = start()
        ref = Process.monitor(conn)
        assert_receive {:DOWN, ^ref, :process, ^conn, :normal}, 1_000
      end)

    assert log =~ "stream closed"
  end

  test "a raising stream is reported as a closure rather than crashing" do
    stub(Transport, :sse_open, fn _url, _headers, _body ->
      {:ok, Stream.map([1], fn _ -> throw(:boom) end)}
    end)

    log =
      capture_log(fn ->
        {:ok, conn} = start()
        ref = Process.monitor(conn)
        assert_receive {:DOWN, ^ref, :process, ^conn, :normal}, 1_000
      end)

    assert log =~ "stream closed"
  end

  test "add_subscriber/2, remove_subscriber/2 and a registered name" do
    stub(Transport, :sse_open, fn _url, _headers, _body -> {:ok, open_stream()} end)
    name = :"trade_events_sse_#{System.unique_integer([:positive])}"

    {:ok, conn} = start(name: name, subscribers: [])
    assert :ok = SSE.add_subscriber(name)
    assert :ok = SSE.remove_subscriber(name)

    stop(conn)
  end
end
