defmodule ExWebull.TransportTest do
  @moduledoc """
  The connection tests stub `ExWebull.Transport` functions wholesale —
  that is the point of the seam — so the pass-through bodies themselves
  need exercising here. Each is called for real against a harmless
  target:

    - an unknown MQTT client id, which `Tortoise311.Connection` answers
      with `{:ok, ref}` without opening a socket,
    - a missing required key, which `Tortoise311.Connection.start_link/1`
      rejects with `KeyError` before it opens anything,
    - a raw TCP listener that accepts but never speaks HTTP/2 — enough
      for `GRPC.Stub.connect/2` and `disconnect/1`.

  `events_subscribe/3` is intentionally not covered here: it blocks
  waiting for the first stream frame, which needs a real gRPC server, so
  it is left to the stubbed startup flows in
  `ExWebull.TradeEvents.ConnectionStartTest`. Nothing here touches the
  network beyond localhost, and none of it copies the giant generated
  modules.
  """
  use ExUnit.Case, async: true

  alias ExWebull.Transport

  test "mqtt_subscribe/3 and mqtt_unsubscribe/2 forward to Tortoise311.Connection" do
    assert {:ok, _ref} = Transport.mqtt_subscribe("no-such-client", "topic", qos: 0)
    assert {:ok, _ref} = Transport.mqtt_unsubscribe("no-such-client", "topic")
  end

  test "mqtt_start_link/1 forwards its opts to Tortoise311.Connection.start_link/1" do
    # The KeyError comes from Tortoise311 itself, proving the (empty)
    # opts keyword made it through the adapter untouched.
    assert_raise KeyError, fn -> Transport.mqtt_start_link([]) end
  end

  test "grpc_connect/2 and grpc_disconnect/1 forward to GRPC.Stub" do
    Process.flag(:trap_exit, true)
    {lsock, port} = start_raw_listener()

    assert {:ok, channel} =
             Transport.grpc_connect("localhost:#{port}", adapter: GRPC.Client.Adapters.Mint)

    assert {:ok, %GRPC.Channel{host: "localhost", port: port}} =
             Transport.grpc_disconnect(channel)

    :ok = :gen_tcp.close(lsock)
  end

  # A TCP listener that accepts connections and never answers, which is
  # all `GRPC.Stub.connect/2` needs to consider the channel up.
  defp start_raw_listener do
    {:ok, lsock} = :gen_tcp.listen(0, [])
    {:ok, port} = :inet.port(lsock)
    parent = self()

    spawn_link(fn ->
      accept_loop(lsock)
      send(parent, :listener_done)
    end)

    {lsock, port}
  end

  defp accept_loop(lsock) do
    case :gen_tcp.accept(lsock) do
      {:ok, socket} ->
        :ok = :gen_tcp.close(socket)
        accept_loop(lsock)

      {:error, _} ->
        :ok
    end
  end
end
