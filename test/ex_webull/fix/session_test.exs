defmodule ExWebull.FIX.SessionTest do
  @moduledoc """
  Drives the FIX session lifecycle — logon, heartbeat exchange, logout
  — against a stubbed `ExWebull.FIX.Transport`, so no socket is opened.

  Why this module cannot be `async: true`: every test here starts the
  `ExWebull.FIX.Session` GenServer, and `init/1` calls the patched
  `ExWebull.FIX.Transport` — as do the send/heartbeat paths — *from the
  GenServer's own process*. Private Mimic stubs are only visible to the
  process that set them up, so the patches must be installed globally
  via `setup :set_mimic_global`, and global Mimic requires
  `async: false`. Same reason as `ExWebull.Mqtt.ConnectionStartTest`.
  """
  use ExUnit.Case, async: false
  use Mimic

  import ExUnit.CaptureLog

  alias ExWebull.FIX
  alias ExWebull.FIX.Message
  alias ExWebull.FIX.Transport

  @soh <<1>>

  setup :set_mimic_global

  setup do
    socket = {:fake_socket, System.unique_integer([:positive])}
    test = self()

    stub(Transport, :connect, fn host, port, opts ->
      send(test, {:connected, host, port, opts})
      {:ok, socket}
    end)

    stub(Transport, :send, fn s, data, opts ->
      send(test, {:sent, s, data, opts})
      :ok
    end)

    stub(Transport, :close, fn s, _opts ->
      send(test, {:closed, s})
      :ok
    end)

    %{socket: socket}
  end

  defp session_opts(overrides \\ []) do
    Keyword.merge(
      [
        host: "fix.example.test",
        port: 8080,
        sender_comp_id: "MYFIRM",
        target_comp_id: "WEBULL",
        username: "user",
        password: "secret"
        # :heartbeat_interval keeps the 30_000 ms default, so its first
        # timer fires well after these tests end and outbound sends stay
        # deterministic.
      ],
      overrides
    )
  end

  # Builds a complete wire message as the Webull side would send it.
  defp server_msg(msg_type, seq, extra \\ []) do
    fields =
      Map.merge(
        %{
          msg_type: msg_type,
          sender_comp_id: "WEBULL",
          target_comp_id: "MYFIRM",
          seq_num: seq,
          sending_time: "20261221-09:30:00"
        },
        Map.new(extra)
      )

    {:ok, wire} = Message.encode(fields)
    wire
  end

  test "connects and sends a Logon on start, and a Logout on stop", %{socket: socket} do
    {:ok, pid} = FIX.start_link(session_opts())

    assert_receive {:connected, "fix.example.test", 8080, opts}
    refute Keyword.get(opts, :tls, false)

    assert_receive {:sent, ^socket, wire, _opts}
    {:ok, msg} = Message.decode(wire)

    assert msg.msg_type == "A"
    assert msg.seq_num == 1
    assert msg.checksum_ok?
    assert {98, "0"} in msg.fields
    assert {108, "30"} in msg.fields
    assert {141, "N"} in msg.fields
    assert {553, "user"} in msg.fields
    assert {554, "secret"} in msg.fields
    assert {49, "MYFIRM"} in msg.fields
    assert {56, "WEBULL"} in msg.fields

    # stop/1 (through the ExWebull.FIX facade) sends Logout and closes.
    :ok = FIX.stop(pid)

    assert_receive {:sent, ^socket, logout_wire, _}
    {:ok, logout} = Message.decode(logout_wire)
    assert logout.msg_type == "5"
    assert logout.seq_num == 2

    assert_receive {:closed, ^socket}
  end

  test "passes :tls through to the transport" do
    {:ok, pid} = FIX.start_link(session_opts(tls: true))

    assert_receive {:connected, "fix.example.test", 8080, opts}
    assert opts[:tls] == true

    FIX.stop(pid)
  end

  test "send_heartbeat/2 sends a Heartbeat with the next sequence number" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}

    assert :ok = FIX.send_heartbeat(pid)

    assert_receive {:sent, _, wire, _}
    {:ok, hb} = Message.decode(wire)
    assert hb.msg_type == "0"
    assert hb.seq_num == 2
    assert hb.checksum_ok?

    FIX.stop(pid)
  end

  test "the heartbeat timer fires periodically" do
    {:ok, pid} = FIX.start_link(session_opts(heartbeat_interval: 25))

    # The Logon goes out first, then timer heartbeats follow.
    assert_receive {:sent, _, _, _}, 1_000
    assert_receive {:sent, _, wire, _}, 2_000
    {:ok, hb} = Message.decode(wire)
    assert hb.msg_type == "0"

    FIX.stop(pid)
  end

  test "answers a peer TestRequest with a heartbeat echoing TestReqID" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}

    send(pid, {:tcp, :fake, server_msg("1", 1, test_req_id: "tr-9")})

    assert_receive {:sent, _, wire, _}, 1_000
    {:ok, reply} = Message.decode(wire)
    assert reply.msg_type == "0"
    assert {112, "tr-9"} in reply.fields
    assert reply.seq_num == 2

    FIX.stop(pid)
  end

  test "accepts a peer Logon and keeps the session alive" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}

    send(pid, {:tcp, :fake, server_msg("A", 1)})
    send(pid, {:ssl, :fake, server_msg("1", 2, test_req_id: "tr-x")})

    assert_receive {:sent, _, wire, _}, 1_000
    {:ok, reply} = Message.decode(wire)
    assert reply.msg_type == "0"
    assert {112, "tr-x"} in reply.fields

    FIX.stop(pid)
  end

  test "fans application messages out to subscribers" do
    {:ok, pid} = FIX.start_link(session_opts(subscribers: [self()]))
    assert_receive {:sent, _, _, _}

    send(pid, {:ssl, :fake, server_msg("8", 1, cl_ord_id: "abc123")})

    assert_receive {:webull_fix_message, msg}, 1_000
    assert msg.msg_type == "8"
    assert msg.seq_num == 1

    FIX.stop(pid)
  end

  test "buffers messages split across chunks" do
    {:ok, pid} = FIX.start_link(session_opts(subscribers: [self()]))
    assert_receive {:sent, _, _, _}

    <<half::binary-size(8), rest::binary>> = server_msg("8", 1) <> server_msg("8", 2)

    send(pid, {:tcp, :fake, half})
    send(pid, {:tcp, :fake, rest})

    assert_receive {:webull_fix_message, m1}, 1_000
    assert m1.seq_num == 1

    assert_receive {:webull_fix_message, m2}, 1_000
    assert m2.seq_num == 2

    FIX.stop(pid)
  end

  test "tracks sequence numbers: a gap jumps the counter, duplicates drop" do
    {:ok, pid} = FIX.start_link(session_opts(subscribers: [self()]))
    assert_receive {:sent, _, _, _}

    log =
      capture_log(fn ->
        # Expected seq 1, peer sends 5: gap logged, counter jumps.
        send(pid, {:tcp, :fake, server_msg("8", 5)})
        assert_receive {:webull_fix_message, m1}, 1_000
        assert m1.seq_num == 5

        send(pid, {:tcp, :fake, server_msg("8", 6)})
        assert_receive {:webull_fix_message, m2}, 1_000
        assert m2.seq_num == 6

        # Seq 6 again is now a duplicate; seq 7 must still arrive.
        send(pid, {:tcp, :fake, server_msg("8", 6)})
        send(pid, {:tcp, :fake, server_msg("8", 7)})
        assert_receive {:webull_fix_message, m3}, 1_000
        assert m3.seq_num == 7
      end)

    assert log =~ "sequence gap"
    assert log =~ "expected 1, got 5"

    FIX.stop(pid)
  end

  test "handles ResendRequest, Reject and SequenceReset" do
    {:ok, pid} = FIX.start_link(session_opts(subscribers: [self()]))
    assert_receive {:sent, _, _, _}

    log =
      capture_log(fn ->
        send(pid, {:tcp, :fake, server_msg("2", 1)})
        send(pid, {:tcp, :fake, server_msg("3", 2, ref_seq_num: 2)})

        # A gap-filling SequenceReset moves the receive counter to
        # NewSeqNo — the next message is expected at 10.
        send(pid, {:tcp, :fake, server_msg("4", 3, new_seq_no: "10", gap_fill_flag: "Y")})

        send(pid, {:tcp, :fake, server_msg("8", 10, cl_ord_id: "xyz")})
        assert_receive {:webull_fix_message, m}, 1_000
        assert m.seq_num == 10
      end)

    assert log =~ "ResendRequest"
    assert log =~ "Reject"
    assert log =~ "GapFill"

    FIX.stop(pid)
  end

  test "drops undecodable messages and survives" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}

    log =
      capture_log(fn ->
        # A complete but structurally broken message (tag "zz").
        send(pid, {:tcp, :fake, "zz=1" <> @soh <> "35=8" <> @soh <> "10=999"})

        # The next valid message is still answered.
        send(pid, {:tcp, :fake, server_msg("1", 1, test_req_id: "z")})
        assert_receive {:sent, _, wire, _}, 1_000
        {:ok, m} = Message.decode(wire)
        assert m.msg_type == "0"
        assert {112, "z"} in m.fields
      end)

    assert log =~ "undecodable"

    FIX.stop(pid)
  end

  test "keeps running when MsgSeqNum (34) is non-numeric" do
    {:ok, pid} = FIX.start_link(session_opts(subscribers: [self()]))
    assert_receive {:sent, _, _, _}

    log =
      capture_log(fn ->
        # A corrupted or desynced stream (or an echo of a message
        # encoded with seq_num: "1x5") delivers a non-numeric tag 34:
        # the session must warn and dispatch, not crash.
        send(pid, {:tcp, :fake, server_msg("8", "1x5", cl_ord_id: "a")})
        assert_receive {:webull_fix_message, m1}, 1_000
        assert m1.msg_type == "8"
        assert m1.seq_num == "1x5"

        # The receive counter did not move; the next in-order message
        # is still processed normally.
        send(pid, {:tcp, :fake, server_msg("8", 1, cl_ord_id: "b")})
        assert_receive {:webull_fix_message, m2}, 1_000
        assert m2.seq_num == 1
      end)

    assert log =~ "non-numeric MsgSeqNum"

    FIX.stop(pid)
  end

  test "acknowledges a peer Logout and stops" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}
    monitor = Process.monitor(pid)

    send(pid, {:tcp, :fake, server_msg("5", 1)})

    assert_receive {:sent, _, wire, _}, 1_000
    {:ok, ack} = Message.decode(wire)
    assert ack.msg_type == "5"
    assert ack.seq_num == 2

    assert_receive {:closed, _}, 1_000
    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}
  end

  test "stops when the socket closes" do
    {:ok, pid} = FIX.start_link(session_opts())
    assert_receive {:sent, _, _, _}
    monitor = Process.monitor(pid)

    send(pid, {:tcp_closed, :fake})

    assert_receive {:DOWN, ^monitor, :process, ^pid, :normal}
  end

  test "fails to start when the connect fails" do
    # init/1 fails, so the linked GenServer exits with the reason;
    # trap it like ExWebull.TradeEvents.ConnectionStartTest does.
    Process.flag(:trap_exit, true)
    expect(Transport, :connect, fn _host, _port, _opts -> {:error, :econnrefused} end)

    assert {:error, {:fix_connect_failed, :econnrefused}} =
             FIX.start_link(session_opts(host: "fix.down.test"))
  end

  test "requires a configured endpoint" do
    # config :ex_webull sets no :fix_host/:fix_port — Webull supplies
    # them at activation. init/1 fails the same way, so trap exits.
    Process.flag(:trap_exit, true)

    assert {:error, {:fix_missing_endpoint, :host}} = FIX.start_link(port: 8080)
    assert {:error, {:fix_missing_endpoint, :port}} = FIX.start_link(host: "fix.example.test")
  end

  test "registers under a name" do
    name = :"fix_named_#{System.unique_integer([:positive])}"

    {:ok, _pid} = FIX.start_link(session_opts(name: name))

    assert_receive {:sent, _, _, _}
    assert :ok = FIX.stop(name)
  end
end
