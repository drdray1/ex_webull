defmodule ExWebull.FIX.TransportTest do
  @moduledoc """
  Exercises the real `:gen_tcp` path of `ExWebull.FIX.Transport`
  against a loopback listener — the session tests stub this module,
  so without these the real connect/send/close code would never run.

  Loopback only (localhost + an ephemeral port): no external network,
  per the repo test rule. The `:tls` branch is not covered here — the
  session tests assert `:tls` is passed through, and a TLS handshake
  would need a certificate this suite does not carry.
  """
  use ExUnit.Case, async: true

  alias ExWebull.FIX.Transport

  test "real TCP connect/send/close round-trip over loopback" do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    parent = self()

    _acceptor =
      spawn_link(fn ->
        {:ok, server_sock} = :gen_tcp.accept(listen, 5_000)
        assert {:ok, "ping"} = :gen_tcp.recv(server_sock, 0, 5_000)
        send(parent, {:received, :ping})
        :ok = :gen_tcp.send(server_sock, "pong")
        # Keep the peer end open long enough for the client to read
        # the reply before the FIN arrives.
        assert_receive {:tcp_closed, server_sock}, 5_000
        :gen_tcp.close(server_sock)
        :gen_tcp.close(listen)
      end)

    assert {:ok, socket} = Transport.connect("127.0.0.1", port, connect_timeout: 5_000)
    assert :ok = Transport.send(socket, "ping", [])

    assert_receive {:tcp, ^socket, "pong"}, 5_000
    assert_receive {:received, :ping}, 5_000

    assert :ok = Transport.close(socket, [])
  end

  test "connecting to a refused port reports the error" do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
    {:ok, port} = :inet.port(listen)
    :ok = :gen_tcp.close(listen)

    assert {:error, reason} = Transport.connect("127.0.0.1", port, connect_timeout: 5_000)
    assert reason in [:econnrefused, :econnaborted, :timeout]
  end
end
