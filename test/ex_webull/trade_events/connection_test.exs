defmodule ExWebull.TradeEvents.ConnectionTest do
  @moduledoc """
  Unit tests exercise the GenServer callbacks directly — `init/1`/`open_stream`
  open a live gRPC stream and are left to integration testing.

  The `terminate/2` check moved here from the synchronous
  `ConnectionStartTest`: it runs in the test process, so a private Mimic
  stub is enough — no `set_mimic_global`, and this module stays
  `async: true`.
  """
  use ExUnit.Case, async: true
  use Mimic

  import ExUnit.CaptureLog

  alias ExWebull.Proto.Events.SubscribeResponse
  alias ExWebull.TradeEvents.Connection
  alias ExWebull.TradeEvents.Event
  alias ExWebull.Transport

  defp state(overrides \\ %{}) do
    Map.merge(%{subscribers: MapSet.new(), channel: nil}, overrides)
  end

  defp from, do: {self(), make_ref()}

  test "add_subscriber adds the pid" do
    assert {:reply, :ok, new_state} =
             Connection.handle_call({:add_subscriber, self()}, from(), state())

    assert MapSet.member?(new_state.subscribers, self())
  end

  test "remove_subscriber drops the pid" do
    s = state(%{subscribers: MapSet.new([self()])})

    assert {:reply, :ok, new_state} =
             Connection.handle_call({:remove_subscriber, self()}, from(), s)

    refute MapSet.member?(new_state.subscribers, self())
  end

  test "handle_info converts a frame to an Event and fans it out" do
    resp = %SubscribeResponse{
      eventType: :SubscribeSuccess,
      subscribeType: 1,
      contentType: "application/json",
      payload: ~s({"orderId":"ORD-1"}),
      requestId: "REQ-1",
      timestamp: 1_700_000_000
    }

    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = Connection.handle_info({:trade_event_frame, resp}, s)

    assert_receive {:webull_trade_event,
                    %Event{event_type: :SubscribeSuccess, payload: %{"orderId" => "ORD-1"}}}
  end

  test "handle_info fans out a double-decoded 1028 position event" do
    event = %{"event_name" => "Number of rate cuts in 2025", "settle_result" => "Yes"}

    resp = %SubscribeResponse{
      eventType: 1028,
      subscribeType: 2,
      contentType: "application/json",
      payload: Jason.encode!(Jason.encode!(event)),
      requestId: "REQ-1",
      timestamp: 1_700_000_000
    }

    s = state(%{subscribers: MapSet.new([self()])})

    assert {:noreply, ^s} = Connection.handle_info({:trade_event_frame, resp}, s)

    assert_receive {:webull_trade_event,
                    %Event{event_type: 1028, subscribe_type: 2, payload: ^event}}
  end

  test "handle_info skips dead subscriber pids" do
    dead = spawn(fn -> :ok end)
    ref = Process.monitor(dead)
    assert_receive {:DOWN, ^ref, :process, ^dead, _}

    resp = %SubscribeResponse{eventType: :Ping, contentType: "text/plain", payload: "ping"}
    s = state(%{subscribers: MapSet.new([dead])})

    assert {:noreply, ^s} = Connection.handle_info({:trade_event_frame, resp}, s)
  end

  test "handle_info stream-closed stops the server" do
    s = state()

    assert capture_log(fn ->
             assert {:stop, :normal, ^s} =
                      Connection.handle_info({:trade_event_stream_closed, :boom}, s)
           end) =~ "stream closed"
  end

  test "handle_info ignores unexpected messages" do
    s = state()
    assert {:noreply, ^s} = Connection.handle_info(:unexpected, s)
  end

  # Moved here from the synchronous `ConnectionStartTest`: `terminate/2`
  # runs in the test process, so a private (non-global) Mimic stub is
  # enough — it does not need `set_mimic_global`.
  @channel :fake_channel

  test "terminate/2 disconnects an open channel" do
    test = self()

    stub(Transport, :grpc_disconnect, fn @channel ->
      send(test, :disconnected)
      {:ok, @channel}
    end)

    assert :ok = Connection.terminate(:normal, %{channel: @channel})
    assert_received :disconnected

    assert :ok = Connection.terminate(:normal, %{channel: nil})
    refute_received :disconnected
  end
end
