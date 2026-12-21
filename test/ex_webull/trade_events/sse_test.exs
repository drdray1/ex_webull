defmodule ExWebull.TradeEvents.SSETest do
  @moduledoc """
  Unit tests exercise the GenServer callbacks directly — `init/1` and
  the stream consumer are left to the `async: false` start test, which
  stubs the `ExWebull.Transport` seam.
  """
  use ExUnit.Case, async: true
  import ExUnit.CaptureLog

  alias ExWebull.TradeEvents.{Event, SSE}

  defp state(overrides \\ %{}) do
    Map.merge(%{subscribers: MapSet.new()}, overrides)
  end

  defp from, do: {self(), make_ref()}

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

  test "add_subscriber adds the pid" do
    assert {:reply, :ok, new_state} =
             SSE.handle_call({:add_subscriber, self()}, from(), state())

    assert MapSet.member?(new_state.subscribers, self())
  end

  test "remove_subscriber drops the pid" do
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:reply, :ok, new_state} =
             SSE.handle_call({:remove_subscriber, self()}, from(), s)

    refute MapSet.member?(new_state.subscribers, self())
  end

  test "handle_info decodes a frame and fans it out, payload double-decoded" do
    frame = %{id: "1", event: "message", data: frame_data()}
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame}, s)

    # The frame's eventType normalizes to the atom the gRPC channel
    # uses, and the JSON-encoded payload string decodes to a map.
    assert_receive {:webull_trade_event,
                    %Event{
                      event_type: :SubscribeSuccess,
                      subscribe_type: 1,
                      content_type: "application/json",
                      payload: %{"orderId" => "ORD-1"},
                      request_id: "REQ-1",
                      timestamp: 1_767_225_600_000
                    }}
  end

  test "a subscribeSuccess frame is logged as a confirmation" do
    frame = %{data: frame_data()}
    s = state(%{subscribers: MapSet.new([self()])})

    assert capture_log(fn ->
             assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame}, s)
           end) =~ "confirmed"
  end

  test "handle_info accepts the raw data text of a frame" do
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame_data()}, s)

    assert_receive {:webull_trade_event, %Event{payload: %{"orderId" => "ORD-1"}}}
  end

  test "handle_info accepts a whole raw SSE block" do
    block = "id: 7\nevent: message\ndata: " <> frame_data() <> "\n\n"
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, block}, s)

    assert_receive {:webull_trade_event, %Event{payload: %{"orderId" => "ORD-1"}}}
  end

  test "ping frames are heartbeats: logged and not fanned out" do
    frame = %{data: frame_data(%{"eventType" => "Ping", "payload" => "{}"})}
    s = state(%{subscribers: MapSet.new([self()])})

    assert capture_log(fn ->
             assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame}, s)
           end) =~ "heartbeat"

    refute_receive {:webull_trade_event, _}
  end

  # Regression guard against `String.to_existing_atom/1`: the
  # :AuthError / :NumOfConnExceed / :SubscribeExpired atoms are only
  # interned once the gRPC proto enum module has loaded, so a cold
  # SSE-only node would crash normalizing these frames.
  test "authError, numOfConnExceed and subscribeExpired frames normalize case-insensitively" do
    for {spell, atom} <- [
          {"authError", :AuthError},
          {"AUTHERROR", :AuthError},
          {"numOfConnExceed", :NumOfConnExceed},
          {"NumOfConnExceed", :NumOfConnExceed},
          {"subscribeExpired", :SubscribeExpired},
          {"SUBSCRIBEEXPIRED", :SubscribeExpired}
        ] do
      s = state(%{subscribers: MapSet.new([self()])})
      frame = %{data: frame_data(%{"eventType" => spell})}

      assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame}, s)

      assert_receive {:webull_trade_event,
                      %Event{event_type: ^atom, payload: %{"orderId" => "ORD-1"}}}
    end
  end

  test "comment-only frames are heartbeats too" do
    frame = %{id: nil, event: nil, data: nil}
    s = state(%{subscribers: MapSet.new([self()])})

    assert capture_log(fn ->
             assert {:noreply, ^s} = SSE.handle_info({:sse_frame, frame}, s)
           end) =~ "heartbeat"

    refute_receive {:webull_trade_event, _}
  end

  test "unknown event types pass through as strings with decoded payloads" do
    data =
      frame_data(%{
        "eventType" => "positionUpdated",
        "payload" => ~s({"accountId":"ACC-1","positions":[]})
      })

    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, %{data: data}}, s)

    assert_receive {:webull_trade_event,
                    %Event{
                      event_type: "positionUpdated",
                      payload: %{"accountId" => "ACC-1", "positions" => []}
                    }}
  end

  test "payloads that are not JSON stay raw strings" do
    data = frame_data(%{"payload" => "not json"})
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, %{data: data}}, s)

    assert_receive {:webull_trade_event, %Event{payload: "not json"}}
  end

  test "unrecognized frames are ignored" do
    s = state(%{subscribers: MapSet.new([self()])})

    for data <- ["", ~s({"foo":1}), ~s(not json at all)] do
      assert capture_log(fn ->
               assert {:noreply, ^s} = SSE.handle_info({:sse_frame, %{data: data}}, s)
             end) =~ "ignoring"
    end

    refute_receive {:webull_trade_event, _}
  end

  test "handle_info skips dead subscriber pids" do
    dead = spawn(fn -> :ok end)
    ref = Process.monitor(dead)
    assert_receive {:DOWN, ^ref, :process, ^dead, _}

    s = state(%{subscribers: MapSet.new([dead])})

    assert {:noreply, ^s} = SSE.handle_info({:sse_frame, %{data: frame_data()}}, s)
  end

  test "handle_info stream-closed stops the server" do
    s = state()

    assert capture_log(fn ->
             assert {:stop, :normal, ^s} =
                      SSE.handle_info({:sse_stream_closed, :boom}, s)
           end) =~ "stream closed"
  end

  test "handle_info ignores unexpected messages" do
    s = state()
    assert {:noreply, ^s} = SSE.handle_info(:unexpected, s)
  end

  test "uuid_v4/0 produces RFC 4122 version-4 strings" do
    id = SSE.uuid_v4()

    assert id =~
             ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}\z/

    refute id == SSE.uuid_v4()
  end
end
