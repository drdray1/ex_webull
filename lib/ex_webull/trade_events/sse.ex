defmodule ExWebull.TradeEvents.SSE do
  @moduledoc """
  GenServer that opens the trade-events Server-Sent Events (SSE)
  channel and forwards each received event to subscribers.

  This is the SSE alternative to the gRPC channel
  (`ExWebull.TradeEvents.Connection`) — same client API, same
  `{:webull_trade_event, %ExWebull.TradeEvents.Event{}}` messages to
  subscribers. Pick a transport with `ExWebull.TradeEvents.start_link/1`
  (option `:transport` or config `:events_transport`) or start this
  module directly.

  ## Usage

      {:ok, pid} =
        ExWebull.TradeEvents.SSE.start_link(
          app_key: "ak",
          app_secret: "sk",
          accounts: ["ACC-1"],
          subscribers: [self()]
        )

      receive do
        {:webull_trade_event, %ExWebull.TradeEvents.Event{} = ev} ->
          IO.inspect(ev)
      end

  ## The subscribe request

  The connection POSTs a `{subscribeType, timestamp, accounts}` JSON
  body to the subscribe endpoint —
  `https://events-api.webull.com/subscribe/sse` in production,
  `https://events-api.sandbox.webull.com/subscribe/sse` in sandbox
  (override with the `:url` option or the `:trade_events_sse_url`
  config) — with the signed `x-app-key` / `x-timestamp` / `x-signature`
  headers (plus the `x-signature-*` scheme headers), a per-request
  generated `x-request-id` (UUID v4), `Content-Type: application/json`
  and the required `Accept: text/event-stream` — the stream does not
  start without it.

  ## Frames

  Each SSE frame's `data:` line is JSON shaped like
  `%{eventType, subscribeType, contentType, payload, requestId, timestamp}`
  where `payload` is itself a JSON-encoded string; both layers are
  decoded and the result delivered to subscribers as
  `{:webull_trade_event, %ExWebull.TradeEvents.Event{}}`.

  A `subscribeSuccess` frame confirms the subscription and is fanned
  out like any other event. `ping` frames and comment-only frames are
  heartbeats: they are logged at debug level and skipped, and the
  connection stays alive.

  Known event types (`subscribeSuccess`, `ping`, `authError`,
  `numOfConnExceed`, `subscribeExpired`, matched case-insensitively)
  are normalized to the same atoms the gRPC channel uses; anything
  else passes through with its raw string `event_type` and a decoded
  payload. TODO: typed handling of position events (`subscribeType: 2`)
  belongs to the position-events work; this module owns the transport
  only.

  ## Stream closure

  Reconnect is handled by the caller, same policy as
  `ExWebull.TradeEvents.Connection`: when the stream closes a warning
  is logged and the process exits normally, so a supervisor can
  restart it (restart re-subscribes). No automatic backoff is done
  here. The consumer process is linked to the connection process, so
  stopping the connection tears down the HTTP connection as well.
  """

  use GenServer
  require Logger

  import Bitwise, only: [band: 2, bor: 2]

  alias ExWebull.TradeEvents.{Event, SSE.Stream}
  alias ExWebull.Transport

  # The event kinds the Webull trade-events service pushes today; the
  # same set the gRPC channel's protobuf enum declares. Event types
  # outside this set pass through untouched.
  @known_event_types ~w(SubscribeSuccess Ping AuthError NumOfConnExceed SubscribeExpired)

  @type t :: GenServer.server()

  # ------------------------------------------------------------------------
  # Client API
  # ------------------------------------------------------------------------

  @doc """
  Starts the SSE trade-events connection.

  ## Options

    - `:app_key` (required)
    - `:app_secret` (required)
    - `:accounts` — list of account ids (required)
    - `:url` — override the SSE subscribe endpoint (e.g. the sandbox
      host); default from `ExWebull.Client.trade_events_sse_url/0`
    - `:subscribe_type` — `1` for trade events, `2` for position
      events (default `1`)
    - `:subscribers` — initial PIDs to receive events
    - `:name` — register under a name
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    gen_opts = if(name, do: [name: name], else: [])
    # init/1 blocks on the consumer's connect verdict; keep the caller
    # timeout above that so a slow TLS handshake doesn't abort start_link.
    GenServer.start_link(__MODULE__, opts, Keyword.put(gen_opts, :timeout, 15_000))
  end

  @doc "Adds a subscriber PID."
  @spec add_subscriber(t(), pid()) :: :ok
  def add_subscriber(pid, subscriber \\ self()),
    do: GenServer.call(pid, {:add_subscriber, subscriber})

  @doc "Removes a subscriber PID."
  @spec remove_subscriber(t(), pid()) :: :ok
  def remove_subscriber(pid, subscriber \\ self()),
    do: GenServer.call(pid, {:remove_subscriber, subscriber})

  @doc "Stops the connection."
  @spec stop(t()) :: :ok
  def stop(pid), do: GenServer.stop(pid, :normal)

  @doc """
  Generates a UUID v4 string, used for the per-request `x-request-id`
  header.
  """
  @spec uuid_v4() :: String.t()
  def uuid_v4 do
    <<u0::32, u1::16, u2::16, u3::16, u4::48>> = :crypto.strong_rand_bytes(16)

    # RFC 4122: version 4 in the high nibble of the third group, and
    # the variant bits (10xx) in the high bits of the fourth group.
    ver = u2 |> band(0x0FFF) |> bor(0x4000)
    variant = u3 |> band(0x3FFF) |> bor(0x8000)

    [hex(u0, 8), hex(u1, 4), hex(ver, 4), hex(variant, 4), hex(u4, 12)]
    |> Enum.join("-")
  end

  defp hex(value, width),
    do: value |> Integer.to_string(16) |> String.downcase() |> String.pad_leading(width, "0")

  # ------------------------------------------------------------------------
  # Server callbacks
  # ------------------------------------------------------------------------

  @impl true
  def init(opts) do
    app_key = Keyword.fetch!(opts, :app_key)
    app_secret = Keyword.fetch!(opts, :app_secret)
    accounts = Keyword.fetch!(opts, :accounts)
    url = Keyword.get(opts, :url, ExWebull.Client.trade_events_sse_url())
    subscribe_type = Keyword.get(opts, :subscribe_type, 1)
    subscribers = Keyword.get(opts, :subscribers, []) |> MapSet.new()
    request_id = uuid_v4()

    body = subscribe_body(subscribe_type, accounts, System.system_time(:millisecond))
    headers = subscribe_headers(app_key, app_secret, body, request_id)

    state = %{
      url: url,
      request_id: request_id,
      accounts: accounts,
      subscribe_type: subscribe_type,
      subscribers: subscribers,
      consumer_pid: nil
    }

    # Mint delivers the connection's socket messages to the process
    # that opened it, so the spawned consumer — not this process —
    # calls `sse_open/3` and then drives the stream itself. `init`
    # blocks here on the consumer's ready/error verdict, so a failed
    # subscribe surfaces as a `start_link/1` error like any other.
    owner = self()

    consumer =
      spawn_link(fn ->
        case Transport.sse_open(url, headers, body) do
          {:ok, stream} ->
            send(owner, {:sse_stream_ready, self()})
            consume(stream, owner)

          {:error, reason} ->
            send(owner, {:sse_stream_open_failed, reason})
        end
      end)

    receive do
      {:sse_stream_open_failed, reason} ->
        # `init/1` stop returns are two-element: `{:stop, reason}` —
        # start_link/1 surfaces it as `{:error, reason}`.
        {:stop, {:trade_events_connect_failed, reason}}

      {:sse_stream_ready, ^consumer} ->
        {:ok, %{state | consumer_pid: consumer}}
    after
      10_000 ->
        Process.exit(consumer, :kill)
        {:stop, {:trade_events_connect_failed, :timeout}}
    end
  end

  @impl true
  def handle_call({:add_subscriber, pid}, _from, state),
    do: {:reply, :ok, %{state | subscribers: MapSet.put(state.subscribers, pid)}}

  def handle_call({:remove_subscriber, pid}, _from, state),
    do: {:reply, :ok, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}

  @impl true
  def handle_info({:sse_frame, frame}, state) do
    case decode_frame(frame) do
      {:event, %Event{} = event} ->
        log_event(event)
        fan_out(state.subscribers, event)
        {:noreply, state}

      :heartbeat ->
        Logger.debug("ExWebull.TradeEvents.SSE heartbeat frame ignored")
        {:noreply, state}

      :ignore ->
        Logger.debug("ExWebull.TradeEvents.SSE ignoring unrecognized frame: #{inspect(frame)}")
        {:noreply, state}
    end
  end

  def handle_info({:sse_stream_closed, reason}, state) do
    Logger.warning("ExWebull.TradeEvents.SSE stream closed: #{inspect(reason)}")
    {:stop, :normal, state}
  end

  def handle_info(msg, state) do
    Logger.debug("ExWebull.TradeEvents.SSE unexpected: #{inspect(msg)}")
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, _state) do
    # The consumer process is linked to this process, so it dies with
    # the connection and the SSE stream's resource cleanup releases the
    # underlying HTTP connection.
    :ok
  end

  # ------------------------------------------------------------------------
  # Internals
  # ------------------------------------------------------------------------

  defp subscribe_body(subscribe_type, accounts, timestamp) do
    Jason.encode!(%{
      subscribeType: subscribe_type,
      timestamp: timestamp,
      accounts: accounts
    })
  end

  defp subscribe_headers(app_key, app_secret, body, request_id) do
    # Same signed-header scheme the gRPC Subscribe RPC uses.
    signed = ExWebull.TradeEvents.Auth.build_metadata(app_key, app_secret, body)

    Enum.map(signed, fn {key, value} -> {key, to_string(value)} end) ++
      [
        {"content-type", "application/json"},
        # Required — the stream does not start without it.
        {"accept", "text/event-stream"},
        {"x-request-id", request_id}
      ]
  end

  defp consume(stream, owner) do
    Enum.each(stream, fn
      {:ok, frame} ->
        send(owner, {:sse_frame, frame})

      {:error, reason} ->
        send(owner, {:sse_stream_closed, reason})
    end)

    send(owner, {:sse_stream_closed, :normal})
  catch
    kind, reason ->
      send(owner, {:sse_stream_closed, {kind, reason}})
  end

  defp fan_out(subscribers, event) do
    for pid <- subscribers, is_pid(pid), Process.alive?(pid) do
      send(pid, {:webull_trade_event, event})
    end
  end

  defp log_event(%Event{event_type: :SubscribeSuccess} = event) do
    Logger.debug(
      "ExWebull.TradeEvents.SSE subscription confirmed (request_id=#{event.request_id})"
    )
  end

  defp log_event(_event), do: :ok

  # Accepts a parsed frame from the stream (`%{id:, event:, data:}`),
  # the raw `data:` text of a frame, or a whole raw SSE block, so
  # callers and tests can feed any of the three.
  defp decode_frame(frame) when is_binary(frame) do
    case Jason.decode(frame) do
      {:ok, _term} -> decode_data(frame)
      {:error, _} -> decode_data(Stream.parse_frame(frame)[:data])
    end
  end

  defp decode_frame(%{data: data}) when is_binary(data), do: decode_data(data)
  defp decode_frame(%{data: nil}), do: :heartbeat
  defp decode_frame(_frame), do: :ignore

  defp decode_data(nil), do: :heartbeat

  defp decode_data(data) do
    case Jason.decode(data) do
      {:ok, %{"eventType" => event_type} = frame} -> to_event(frame, event_type)
      _other -> :ignore
    end
  end

  defp to_event(frame, event_type) do
    case normalize_event_type(event_type) do
      :Ping ->
        :heartbeat

      event_type ->
        {:event,
         %Event{
           event_type: event_type,
           subscribe_type: frame["subscribeType"],
           content_type: frame["contentType"],
           payload: decode_payload(frame["payload"]),
           request_id: frame["requestId"],
           timestamp: frame["timestamp"]
         }}
    end
  end

  # Maps known event-type spellings (any case) onto the atoms the gRPC
  # channel uses; unknown ones are kept as-is (parsed generically — see
  # the TODO in the moduledoc).
  #
  # `String.to_atom/1`, not `to_existing_atom/1`: the :AuthError,
  # :NumOfConnExceed and :SubscribeExpired atoms are only interned once
  # `ExWebull.Proto.Events.EventType` has loaded, and an SSE-only node
  # that never touches the gRPC path may not have loaded it before the
  # first frame arrives — `to_existing_atom/1` would crash the GenServer
  # on such frames. The input is whitelisted against
  # `@known_event_types`, so the atom table grows by at most five atoms.
  defp normalize_event_type(event_type) when is_binary(event_type) do
    downcased = String.downcase(event_type)

    Enum.find_value(@known_event_types, event_type, fn known ->
      if String.downcase(known) == downcased, do: String.to_atom(known)
    end)
  end

  defp normalize_event_type(event_type), do: event_type

  # The SSE frame `payload` is itself a JSON-encoded string, so it is
  # decoded a second time (the frame's `data:` line being the first);
  # anything that does not decode is passed through as raw text.
  # TODO: typed handling of decoded payloads belongs to the
  # position-events work.
  defp decode_payload(payload) when is_binary(payload) do
    case Jason.decode(payload) do
      {:ok, term} -> term
      {:error, _} -> payload
    end
  end

  defp decode_payload(payload), do: payload
end
