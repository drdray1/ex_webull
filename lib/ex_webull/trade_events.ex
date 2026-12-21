defmodule ExWebull.TradeEvents do
  @moduledoc """
  Entry point for the trade-events stream.

  Two transports deliver the same `{:webull_trade_event,
  %ExWebull.TradeEvents.Event{}}` messages:

    * `ExWebull.TradeEvents.Connection` — gRPC (the default)
    * `ExWebull.TradeEvents.SSE` — Server-Sent Events

  Only one active subscription per app key is allowed across both
  transports combined, so pick one. The transport is selected with the
  `:transport` option or the `:events_transport` app config; anything
  unset defaults to the gRPC channel:

      config :ex_webull, :config, events_transport: :sse

      {:ok, conn} =
        ExWebull.TradeEvents.start_link(
          app_key: "ak",
          app_secret: "sk",
          accounts: ["ACC-1"],
          subscribers: [self()]
        )
  """

  @doc """
  Starts a trade-events connection on the selected transport.

  Accepts the same options as `ExWebull.TradeEvents.Connection.start_link/1`
  and `ExWebull.TradeEvents.SSE.start_link/1` (plus each module's own
  extras: `:host`/`:port` for gRPC, `:url` for SSE). `:transport` (or
  config `:events_transport`) selects `:grpc` (default) or `:sse`.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    case transport(opts) do
      :grpc -> ExWebull.TradeEvents.Connection.start_link(opts)
      :sse -> ExWebull.TradeEvents.SSE.start_link(opts)
    end
  end

  @doc """
  Resolves the transport for `opts`: the `:transport` option wins over
  the `:events_transport` app config, which defaults to `:grpc`.
  """
  @spec transport(keyword()) :: :grpc | :sse
  def transport(opts) do
    case Keyword.get(opts, :transport, ExWebull.Client.events_transport()) do
      transport when transport in [:grpc, :sse] ->
        transport

      other ->
        raise ArgumentError,
              "unknown :transport #{inspect(other)} (expected :grpc or :sse)"
    end
  end
end
