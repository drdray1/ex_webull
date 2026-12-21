defmodule ExWebull.Transport do
  @moduledoc """
  Thin pass-through adapter over the external transport calls the two
  streaming GenServers make: the MQTT broker connection
  (`Tortoise311.Connection`) and the trade-events gRPC stream
  (`GRPC.Stub` plus the generated
  `ExWebull.Proto.Events.EventService.Stub`).

  Every function here is a pure forward to the underlying module with
  identical arguments — there is no behaviour of its own to tune. The
  module exists as a test seam: `Tortoise311.Connection` and `GRPC.Stub`
  are large generated modules, and Mimic's one-shot BEAM patch cost for
  copying and patching them (roughly 160-180 ms and 47-65 ms on the dev
  machine) was charged to whichever test first stubbed them, which is
  most of the suite's Mimic overhead. The connection tests copy and stub
  this small module instead (see `test/test_helper.exs`).

  `ExWebull.Mqtt.Connection`, `ExWebull.TradeEvents.Connection`, and
  `ExWebull.TradeEvents.SSE` are the intended callers; nothing else
  should go through here.
  """

  @doc """
  Starts an MQTT connection process.

  Forwards to `Tortoise311.Connection.start_link/1` with identical
  arguments.
  """
  @spec mqtt_start_link(keyword()) :: GenServer.on_start()
  def mqtt_start_link(opts), do: Tortoise311.Connection.start_link(opts)

  @doc """
  Subscribes to an MQTT topic on an existing connection.

  Forwards to `Tortoise311.Connection.subscribe/3` with identical
  arguments.
  """
  @spec mqtt_subscribe(pid() | atom() | String.t(), String.t(), keyword()) :: term()
  def mqtt_subscribe(client_id, topic, opts),
    do: Tortoise311.Connection.subscribe(client_id, topic, opts)

  @doc """
  Unsubscribes from an MQTT topic on an existing connection.

  Forwards to `Tortoise311.Connection.unsubscribe/2` with identical
  arguments.
  """
  @spec mqtt_unsubscribe(pid() | atom() | String.t(), String.t()) :: term()
  def mqtt_unsubscribe(client_id, topic),
    do: Tortoise311.Connection.unsubscribe(client_id, topic)

  @doc """
  Opens a gRPC channel to `target`.

  Forwards to `GRPC.Stub.connect/2` with identical arguments.
  """
  @spec grpc_connect(String.t(), keyword()) :: {:ok, term()} | {:error, term()}
  def grpc_connect(target, opts), do: GRPC.Stub.connect(target, opts)

  @doc """
  Disconnects a gRPC channel.

  Forwards to `GRPC.Stub.disconnect/1` with identical arguments.
  """
  @spec grpc_disconnect(term()) :: {:ok, term()} | {:error, term()}
  def grpc_disconnect(channel), do: GRPC.Stub.disconnect(channel)

  @doc """
  Opens the trade-events server-streaming RPC on a channel.

  Forwards to
  `ExWebull.Proto.Events.EventService.Stub.subscribe/3` with identical
  arguments.
  """
  @spec events_subscribe(term(), ExWebull.Proto.Events.SubscribeRequest.t(), keyword()) ::
          {:ok, Enumerable.t()} | {:error, term()}
  def events_subscribe(channel, request, opts),
    do: ExWebull.Proto.Events.EventService.Stub.subscribe(channel, request, opts)

  @doc """
  Opens the trade-events SSE channel at `url`.

  Forwards to `ExWebull.TradeEvents.SSE.Stream.open/3` with identical
  arguments; the returned stream yields `{:ok, frame} | {:error, reason}`
  elements (see that module for the shape of `frame`).
  """
  @spec sse_open(String.t(), [{String.t(), String.t()}], iodata()) ::
          {:ok, Enumerable.t()} | {:error, term()}
  def sse_open(url, headers, body),
    do: ExWebull.TradeEvents.SSE.Stream.open(url, headers, body)
end
