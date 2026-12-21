defmodule ExWebull.FIX.Session do
  @moduledoc """
  GenServer driving a Webull FIX session: TCP (or TLS) connectivity,
  Logon, heartbeat exchange, sequence-number tracking, and Logout.

  See `ExWebull.FIX` for the wire format, the supported message types
  (Webull FIX profile v1.9, based on FIX 4.2), and what is out of
  scope — application-layer messages and gap fill / message recovery
  are follow-ups.

  ## Usage

      {:ok, fix} =
        ExWebull.FIX.Session.start_link(
          host: "fix.example.test",
          port: 8080,
          sender_comp_id: "MYFIRM",
          target_comp_id: "WEBULL",
          username: "user",
          password: "secret",
          subscribers: [self()]
        )

      ExWebull.FIX.Session.send_heartbeat(fix)
      ExWebull.FIX.Session.stop(fix)

  `start_link/1` connects and sends the Logon (`35=A`) immediately.
  Decoded inbound messages are fanned out to `:subscribers` as
  `{:webull_fix_message, decoded_map}` — the shape documented on
  `ExWebull.FIX.Message.decode/1`.

  ## Options

    - `:host` / `:port` — the FIX endpoint. Defaults come from
      `ExWebull.Client.fix_endpoint/0`; Webull supplies them (with the
      credentials) when the session is activated, so set them in config
      or pass them here.
    - `:sender_comp_id` / `:target_comp_id` — tags 49/56.
    - `:username` / `:password` — Logon tags 553/554; Webull always
      requires them.
    - `:tls` — connect with `:ssl` instead of `:gen_tcp` (default
      `false`). Whether Webull sessions use TLS is decided during
      onboarding.
    - `:heartbeat_interval` — milliseconds between outbound heartbeats
      (default 30_000; the Webull FIX spec fixes HeartBtInt at 30s).
      `0` disables the timer.
    - `:next_out_seq` — first outbound sequence number (tag 34);
      sequence numbers persist across sessions per the Webull FAQ, so
      resume from the last acknowledged value after a restart.
      Default 1.
    - `:subscribers` — PIDs receiving `{:webull_fix_message, ...}`.
    - `:transport` — override the `ExWebull.FIX.Transport` seam (tests).
    - `:name` — register the GenServer under a name.
  """

  use GenServer
  require Logger

  alias ExWebull.FIX.Message
  alias ExWebull.FIX.Transport

  @type t :: GenServer.server()

  @doc """
  Starts a FIX session; connects and sends the Logon on init.

  See the module attributes for options. Returns
  `{:error, {:fix_connect_failed, reason}}` when the socket cannot be
  opened and `{:error, {:fix_missing_endpoint, :host | :port}}` when no
  endpoint is configured.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
  end

  @doc """
  Sends a Heartbeat (`35=0`). With a `test_req_id` it also carries tag
  112 — the reply to the peer's TestRequest.
  """
  @spec send_heartbeat(t(), String.t() | nil) :: :ok | {:error, term()}
  def send_heartbeat(server, test_req_id \\ nil),
    do: GenServer.call(server, {:send_heartbeat, test_req_id})

  @doc """
  Sends Logout (35=5) when still connected, closes the socket, and
  stops the session.
  """
  @spec stop(t()) :: :ok
  def stop(server) do
    try do
      GenServer.stop(server, :normal)
    catch
      :exit, _reason -> :ok
    end
  end

  # ------------------------------------------------------------------

  @impl true
  def init(opts) do
    {config_host, config_port} = ExWebull.Client.fix_endpoint()
    host = Keyword.get(opts, :host, config_host)
    port = Keyword.get(opts, :port, config_port)

    cond do
      is_nil(host) -> {:stop, {:fix_missing_endpoint, :host}}
      is_nil(port) -> {:stop, {:fix_missing_endpoint, :port}}
      true -> do_init(opts, host, port)
    end
  end

  defp do_init(opts, host, port) do
    transport = Keyword.get(opts, :transport, Transport)
    conn_opts = Keyword.take(opts, [:tls, :connect_timeout])

    case transport.connect(host, port, conn_opts) do
      {:ok, socket} ->
        state =
          opts
          |> initial_state(socket, transport, conn_opts)
          |> send_logon()
          |> schedule_heartbeat()

        {:ok, state}

      {:error, reason} ->
        {:stop, {:fix_connect_failed, reason}}
    end
  end

  defp initial_state(opts, socket, transport, conn_opts) do
    %{
      transport: transport,
      conn_opts: conn_opts,
      socket: socket,
      connected?: true,
      sender_comp_id: Keyword.get(opts, :sender_comp_id, ""),
      target_comp_id: Keyword.get(opts, :target_comp_id, ""),
      username: Keyword.get(opts, :username, ""),
      password: Keyword.get(opts, :password, ""),
      heartbeat_interval: Keyword.get(opts, :heartbeat_interval, 30_000),
      next_out_seq: Keyword.get(opts, :next_out_seq, 1),
      next_in_seq: 1,
      logged_on?: false,
      buffer: "",
      subscribers: MapSet.new(Keyword.get(opts, :subscribers, []))
    }
  end

  # ------------------------------------------------------------------
  # Outbound messages
  # ------------------------------------------------------------------

  defp send_logon(state) do
    extra = [
      encrypt_method: "0",
      heartbt_int: Integer.to_string(div(state.heartbeat_interval, 1000)),
      reset_seq_num_flag: "N",
      username: state.username,
      password: state.password
    ]

    send_message!(state, "A", extra)
  end

  defp send_heartbeat!(state, test_req_id) do
    extra = if test_req_id, do: [test_req_id: to_string(test_req_id)], else: []
    send_message!(state, "0", extra)
  end

  defp send_message!(state, msg_type, extra) do
    fields =
      Map.merge(
        %{
          msg_type: msg_type,
          sender_comp_id: state.sender_comp_id,
          target_comp_id: state.target_comp_id
        },
        Map.new(extra)
      )

    case Message.encode(fields, seq_num: state.next_out_seq) do
      {:ok, wire} ->
        send_wire(%{state | next_out_seq: state.next_out_seq + 1}, wire)

      {:error, reason} ->
        Logger.warning("ExWebull.FIX.Session: could not encode #{msg_type}: #{inspect(reason)}")

        state
    end
  end

  defp send_wire(state, wire) do
    case state.transport.send(state.socket, wire, state.conn_opts) do
      :ok ->
        state

      {:error, reason} ->
        Logger.warning("ExWebull.FIX.Session: send failed: #{inspect(reason)}")
        state
    end
  end

  defp schedule_heartbeat(%{heartbeat_interval: interval} = state) when interval > 0 do
    _ref = Process.send_after(self(), :fix_heartbeat, interval)
    state
  end

  defp schedule_heartbeat(state), do: state

  defp close_socket(%{socket: nil} = state), do: state

  defp close_socket(state) do
    _ = state.transport.close(state.socket, state.conn_opts)
    state
  end

  # ------------------------------------------------------------------

  @impl true
  def handle_call({:send_heartbeat, test_req_id}, _from, state) do
    case state.connected? do
      true -> {:reply, :ok, send_heartbeat!(state, test_req_id)}
      false -> {:reply, {:error, :not_connected}, state}
    end
  end

  @impl true
  def handle_info({tag, _socket, data}, state) when tag in [:tcp, :ssl] do
    process_bytes(data, state)
  end

  def handle_info({tag, _socket}, state)
      when tag in [:tcp_closed, :ssl_closed] do
    Logger.debug("ExWebull.FIX.Session: connection closed (#{tag})")
    {:stop, :normal, %{state | socket: nil, connected?: false}}
  end

  def handle_info({tag, _socket, reason}, state) when tag in [:tcp_error, :ssl_error] do
    Logger.warning("ExWebull.FIX.Session: socket error (#{tag}): #{inspect(reason)}")
    {:stop, :normal, %{state | socket: nil, connected?: false}}
  end

  def handle_info(:fix_heartbeat, %{connected?: true} = state) do
    {:noreply, state |> send_heartbeat!(nil) |> schedule_heartbeat()}
  end

  def handle_info(:fix_heartbeat, state), do: {:noreply, state}

  def handle_info(msg, state) do
    Logger.debug("ExWebull.FIX.Session unexpected: #{inspect(msg)}")
    {:noreply, state}
  end

  @impl true
  def terminate(
        _reason,
        %{
          socket: socket,
          connected?: true,
          transport: transport,
          conn_opts: conn_opts
        } = state
      ) do
    # Best-effort Logout on the way out; the peer may already be gone.
    _ =
      with {:ok, wire} <-
             Message.encode(
               %{
                 msg_type: "5",
                 sender_comp_id: state.sender_comp_id,
                 target_comp_id: state.target_comp_id
               },
               seq_num: state.next_out_seq
             ),
           :ok <- transport.send(socket, wire, conn_opts) do
        :ok
      end

    _ = transport.close(socket, conn_opts)
    :ok
  end

  def terminate(_reason, _state), do: :ok

  # ------------------------------------------------------------------
  # Inbound processing
  # ------------------------------------------------------------------

  defp process_bytes(data, state) do
    {messages, rest} = split_messages(state.buffer <> data)

    messages
    |> Enum.reduce_while({:ok, %{state | buffer: rest}}, fn wire, {:ok, acc} ->
      case handle_wire(wire, acc) do
        {:cont, acc} -> {:cont, {:ok, acc}}
        {:stop, acc} -> {:halt, {:stop, acc}}
      end
    end)
    |> case do
      {:stop, state} -> {:stop, :normal, state}
      {:ok, state} -> {:noreply, state}
    end
  end

  # Splits a receive buffer into complete FIX messages. Every field is
  # SOH-terminated; a message ends with its CheckSum field (tag 10),
  # whose value is exactly three bytes and which carries no delimiter
  # of its own (a trailing SOH some stacks append is tolerated).
  # Anything after the three checksum bytes starts the next message.
  # Returns {complete_messages, leftover}; the leftover holds a
  # partial trailing message for the next chunk.
  defp split_messages(buffer), do: do_split(buffer, "", [])

  defp do_split(<<>>, pending, acc), do: {Enum.reverse(acc), pending}

  # Whitespace between messages (some stacks append CR/LF) is skipped;
  # a segment boundary never legitimately starts with one.
  defp do_split(<<c, _::binary>> = buffer, pending, acc)
       when c in [?\s, ?\r, ?\n] do
    do_split(binary_part(buffer, 1, byte_size(buffer) - 1), pending, acc)
  end

  defp do_split(buffer, pending, acc) do
    if String.starts_with?(buffer, "10=") and byte_size(buffer) >= 6 do
      # At a CheckSum field: the checksum is exactly the three bytes
      # after "10="; the message ends there and whatever follows is
      # the start of the next one.
      <<_head::binary-3, checksum::binary-3, tail::binary>> = buffer
      do_split(tail, "", [pending <> "10=" <> checksum | acc])
    else
      case :binary.match(buffer, <<1>>) do
        {pos, 1} ->
          segment = binary_part(buffer, 0, pos + 1)
          rest = binary_part(buffer, pos + 1, byte_size(buffer) - pos - 1)

          if segment == <<1>> do
            # Stray delimiter — skip it.
            do_split(rest, pending, acc)
          else
            do_split(rest, pending <> segment, acc)
          end

        :nomatch ->
          # No delimiter yet — keep everything for the next chunk.
          {Enum.reverse(acc), pending <> buffer}
      end
    end
  end

  defp handle_wire(wire, state) do
    case Message.decode(wire) do
      {:ok, msg} ->
        unless msg.checksum_ok?,
          do:
            Logger.warning(
              "ExWebull.FIX.Session: message failed its checksum; the stream may be desynced"
            )

        route(msg, state)

      {:error, reason} ->
        Logger.warning("ExWebull.FIX.Session: dropping undecodable message: #{inspect(reason)}")
        {:cont, state}
    end
  end

  # Sequence-number tracking (tag 34): an in-order message advances
  # `next_in_seq` and is processed; a duplicate is ignored; a gap is
  # logged and the counter jumps — gap fill is a follow-up.
  defp route(%{msg_type: nil}, state) do
    Logger.warning("ExWebull.FIX.Session: dropping message without MsgType (35)")
    {:cont, state}
  end

  defp route(%{seq_num: nil} = msg, state), do: dispatch(msg, state)

  # A non-numeric tag 34 — a corrupted or desynced stream, or an echo
  # of `Message.encode(fields, seq_num: "x")` — can be neither compared
  # nor incremented; like the malformed NewSeqNo (tag 36) fallback,
  # leave the receive counter alone and dispatch the message anyway.
  defp route(%{seq_num: seq_num} = msg, state) when not is_integer(seq_num) do
    Logger.warning(
      "ExWebull.FIX.Session: non-numeric MsgSeqNum (34): #{inspect(seq_num)}; " <>
        "dispatching without advancing the sequence counter"
    )

    dispatch(msg, state)
  end

  defp route(msg, %{next_in_seq: next} = state) do
    cond do
      msg.seq_num < next ->
        Logger.debug("ExWebull.FIX.Session: ignoring duplicate seq #{msg.seq_num}")
        {:cont, state}

      msg.seq_num > next ->
        Logger.warning(
          "ExWebull.FIX.Session: sequence gap — expected #{next}, got #{msg.seq_num}; " <>
            "gap fill is a follow-up"
        )

        dispatch(msg, %{state | next_in_seq: msg.seq_num + 1})

      true ->
        dispatch(msg, %{state | next_in_seq: next + 1})
    end
  end

  defp dispatch(%{msg_type: "A"}, state) do
    Logger.debug("ExWebull.FIX.Session: logon accepted")
    {:cont, %{state | logged_on?: true}}
  end

  defp dispatch(%{msg_type: "0"} = msg, state) do
    # A heartbeat carrying a TestReqID answers the peer's TestRequest;
    # a plain heartbeat needs no reply.
    case field_value(msg, 112) do
      nil -> {:cont, state}
      id -> {:cont, send_heartbeat!(state, id)}
    end
  end

  defp dispatch(%{msg_type: "1"} = msg, state) do
    # TestRequest: answer with a heartbeat carrying the same TestReqID.
    # The Webull FIX profile has no separate TestResponse message — tag
    # 2 is ResendRequest.
    {:cont, send_heartbeat!(state, field_value(msg, 112))}
  end

  defp dispatch(%{msg_type: "2"}, state) do
    # ResendRequest — gap fill / message recovery is a follow-up.
    Logger.debug("ExWebull.FIX.Session: ResendRequest received; gap fill is a follow-up")
    {:cont, state}
  end

  defp dispatch(%{msg_type: "3"} = msg, state) do
    Logger.warning("ExWebull.FIX.Session: session Reject received: #{inspect(msg.fields)}")
    {:cont, state}
  end

  defp dispatch(%{msg_type: "4"} = msg, state) do
    # SequenceReset. NewSeqNo (36) is the sequence number the *next*
    # message will carry, so the receive counter moves to it. With
    # GapFillFlag=Y the peer is gap-filling — a follow-up — but the
    # counter still moves.
    if field_value(msg, 123) == "Y" do
      Logger.debug("ExWebull.FIX.Session: GapFill received; gap fill handling is a follow-up")
    end

    case field_value(msg, 36) do
      nil ->
        {:cont, state}

      value ->
        case Integer.parse(value) do
          {new, ""} -> {:cont, %{state | next_in_seq: new}}
          _ -> {:cont, state}
        end
    end
  end

  defp dispatch(%{msg_type: "5"}, state) do
    # Logout: acknowledge, close, and stop.
    Logger.debug("ExWebull.FIX.Session: peer logout")
    state = send_message!(state, "5", [])
    state = close_socket(state)
    {:stop, %{state | socket: nil, connected?: false, logged_on?: false}}
  end

  defp dispatch(msg, state) do
    # Application-layer and unknown messages are fanned out to
    # subscribers; session-level messages above are handled internally.
    fanout(state.subscribers, {:webull_fix_message, msg})
    {:cont, state}
  end

  defp field_value(msg, tag) do
    Enum.find_value(msg.fields, fn {t, v} -> if t == tag, do: v end)
  end

  defp fanout(pids, msg) do
    for pid <- pids, is_pid(pid), Process.alive?(pid), do: send(pid, msg)
    :ok
  end
end
