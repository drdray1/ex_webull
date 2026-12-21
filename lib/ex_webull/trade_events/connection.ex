defmodule ExWebull.TradeEvents.Connection do
  @moduledoc """
  GenServer that opens the trade-events gRPC server-streaming RPC and
  forwards each received event to subscribers.

  Two subscription kinds are supported (via `:subscribe_type`, see
  `start_link/1`):

    - `:trade` (`subscribe_type: 1`, the default) — order status
      change events.
    - `:position` (`subscribe_type: 2`) — event contract position
      settlement events. Business frames arrive with `eventType: 1028`
      and a payload that may be JSON-encoded twice;
      `ExWebull.TradeEvents.Event` handles both.

  Subscribers get `{:webull_trade_event, %ExWebull.TradeEvents.Event{}}`
  messages.

  ## Single active subscription

  One app key can hold only ONE active subscription at a time, across
  the gRPC and SSE transports. While a subscription is active, a new
  subscribe request for the same app key is rejected and the active one
  is unaffected — stop this connection (`stop/1`) before re-subscribing
  with a different kind.

  ## Usage

      {:ok, pid} =
        ExWebull.TradeEvents.Connection.start_link(
          app_key: "ak",
          app_secret: "sk",
          accounts: ["ACC-1"],
          subscribers: [self()]
        )

      receive do
        {:webull_trade_event, %ExWebull.TradeEvents.Event{} = ev} ->
          IO.inspect(ev)
      end

  Reconnect is handled by the caller — if the stream closes, the
  process exits normally and supervisors can choose to restart it.
  """

  use GenServer
  require Logger

  alias ExWebull.Proto.Events.{SubscribeRequest, SubscribeResponse}
  alias ExWebull.TradeEvents.{Auth, Event}
  alias ExWebull.Transport

  @type t :: GenServer.server()

  # ------------------------------------------------------------------------
  # Client API
  # ------------------------------------------------------------------------

  @doc """
  Starts the trade-events connection.

  ## Subscription kinds

  The subscription kind is chosen with `:subscribe_type`:

    - `:trade` (or `1`, the default) — order status change events.
    - `:position` (or `2`) — event contract position settlement
      events; delivered as `eventType: 1028` frames (see
      `ExWebull.TradeEvents.Event`).

  Any other non-negative integer is forwarded as-is for forward
  compatibility. Anything else stops the connection with
  `{:error, {:invalid_subscribe_type, value}}`.

  One app key can hold only one active subscription at a time, across
  the gRPC and SSE transports: while a subscription is active, a new
  subscribe request for the same app key is rejected and the active one
  is unaffected. Unsubscribe (stop this connection), then re-subscribe
  to switch kinds.

  ## Options

    - `:app_key` (required)
    - `:app_secret` (required)
    - `:accounts` — list of account ids (required)
    - `:host` / `:port` — override default events gRPC endpoint
    - `:subscribe_type` — `:trade`/`1` (default) or `:position`/`2`
    - `:subscribers` — initial PIDs to receive events
    - `:name` — register under a name
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    {name, opts} = Keyword.pop(opts, :name)
    GenServer.start_link(__MODULE__, opts, if(name, do: [name: name], else: []))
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

  # ------------------------------------------------------------------------
  # Server callbacks
  # ------------------------------------------------------------------------

  @impl true
  def init(opts) do
    app_key = Keyword.fetch!(opts, :app_key)
    app_secret = Keyword.fetch!(opts, :app_secret)
    accounts = Keyword.fetch!(opts, :accounts)
    {default_host, default_port} = ExWebull.Client.trade_events_endpoint()
    host = Keyword.get(opts, :host, default_host)
    port = Keyword.get(opts, :port, default_port)

    with {:ok, subscribe_type} <- fetch_subscribe_type(opts) do
      subscribers = Keyword.get(opts, :subscribers, []) |> MapSet.new()

      state = %{
        app_key: app_key,
        app_secret: app_secret,
        accounts: accounts,
        host: host,
        port: port,
        subscribe_type: subscribe_type,
        subscribers: subscribers,
        channel: nil,
        consumer_pid: nil
      }

      case open_stream(state) do
        {:ok, state} -> {:ok, state}
        {:error, reason} -> {:stop, {:trade_events_connect_failed, reason}}
      end
    end
  end

  # `:trade` and `:position` are this library's names for the wire
  # values `1` and `2`. Integers are forwarded unchanged so future
  # server-side subscription types keep working without a library
  # change.
  defp fetch_subscribe_type(opts) do
    case Keyword.get(opts, :subscribe_type, 1) do
      :trade -> {:ok, 1}
      :position -> {:ok, 2}
      value when is_integer(value) and value >= 0 -> {:ok, value}
      other -> {:error, {:invalid_subscribe_type, other}}
    end
  end

  @impl true
  def handle_call({:add_subscriber, pid}, _from, state),
    do: {:reply, :ok, %{state | subscribers: MapSet.put(state.subscribers, pid)}}

  def handle_call({:remove_subscriber, pid}, _from, state),
    do: {:reply, :ok, %{state | subscribers: MapSet.delete(state.subscribers, pid)}}

  @impl true
  def handle_info({:trade_event_frame, %SubscribeResponse{} = resp}, state) do
    event = Event.from_proto(resp)

    for pid <- state.subscribers, is_pid(pid), Process.alive?(pid) do
      send(pid, {:webull_trade_event, event})
    end

    {:noreply, state}
  end

  def handle_info({:trade_event_stream_closed, reason}, state) do
    Logger.warning("ExWebull.TradeEvents.Connection stream closed: #{inspect(reason)}")
    {:stop, :normal, state}
  end

  def handle_info(msg, state) do
    Logger.debug("ExWebull.TradeEvents.Connection unexpected: #{inspect(msg)}")
    {:noreply, state}
  end

  @impl true
  def terminate(_reason, state) do
    if state.channel, do: Transport.grpc_disconnect(state.channel)
    :ok
  end

  # ------------------------------------------------------------------------
  # Internals
  # ------------------------------------------------------------------------

  defp open_stream(state) do
    target = "#{state.host}:#{state.port}"
    cred = GRPC.Credential.new(ssl: [verify: :verify_peer, cacerts: :public_key.cacerts_get()])

    request = %SubscribeRequest{
      subscribeType: state.subscribe_type,
      timestamp: System.system_time(:millisecond),
      accounts: state.accounts
    }

    payload = SubscribeRequest.encode(request) |> IO.iodata_to_binary()
    metadata = Auth.build_metadata(state.app_key, state.app_secret, payload)

    # grpc 1.0 defaults to the Gun adapter and makes gun an optional dep; we
    # ask for Mint explicitly so the transport matches what we actually pull in.
    with {:ok, channel} <-
           Transport.grpc_connect(target, cred: cred, adapter: GRPC.Client.Adapters.Mint),
         {:ok, stream} <- Transport.events_subscribe(channel, request, metadata: metadata) do
      owner = self()
      pid = spawn_link(fn -> consume(stream, owner) end)
      {:ok, %{state | channel: channel, consumer_pid: pid}}
    end
  end

  defp consume(stream, owner) do
    Enum.each(stream, fn
      {:ok, %SubscribeResponse{} = resp} ->
        send(owner, {:trade_event_frame, resp})

      {:error, reason} ->
        send(owner, {:trade_event_stream_closed, reason})
    end)

    send(owner, {:trade_event_stream_closed, :normal})
  catch
    kind, reason ->
      send(owner, {:trade_event_stream_closed, {kind, reason}})
  end
end
