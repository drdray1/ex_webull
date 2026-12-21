defmodule ExWebull do
  @moduledoc """
  Elixir client for the [Webull OpenAPI](https://developer.webull.com/apis/docs/).

  Covers the HTTP Trading, Broker API, Market Data, Instrument, and
  Fundamentals endpoints, the MQTT market-data stream, and the gRPC
  trade-events stream.

  ## Three clients

  Trading, market data, and the Broker API live on different hosts:

      trade  = ExWebull.Client.new("app_key", "app_secret")
      md     = ExWebull.Client.new_market_data("app_key", "app_secret")
      broker = ExWebull.Client.new_broker("app_key", "app_secret")

      {:ok, balances} = ExWebull.Broker.balances(broker, account_id: "ACC-1")

  With Two-Factor Authentication enabled, create and verify an access
  token first — see `ExWebull.Token`.

  ## Modules

  | Area | Module |
  |---|---|
  | Accounts | `ExWebull.Account`, `ExWebull.Assets` |
  | Orders and activity | `ExWebull.Trading` |
  | Broker API (FD / Omni-Sub) | `ExWebull.Broker` |
  | Instrument reference data | `ExWebull.Instruments` |
  | Market data | `ExWebull.MarketData.Stock`, `.Option`, `.Futures`, `.Crypto`, `.Event` |
  | Ranked lists and watchlists | `ExWebull.MarketData.Screener`, `.Watchlist` |
  | Streaming subscriptions | `ExWebull.MarketData.Streaming`, `ExWebull.Mqtt.Connection` |
  | Fundamentals | `ExWebull.Fundamentals.Stock`, `.Financial`, `.Fund`, `.Institutional` |
  | News | `ExWebull.News` |
  | Community | `ExWebull.Community` |
  | Auth | `ExWebull.Token`, `ExWebull.OAuth`, `ExWebull.Auth` |
  | Trade events | `ExWebull.TradeEvents`, `ExWebull.TradeEvents.Connection` (gRPC), `ExWebull.TradeEvents.SSE` |

  ## Quick start — trading

      {:ok, accounts} = ExWebull.Account.list(trade)
      {:ok, balance} = ExWebull.Assets.balance(trade, "ACC-1")

      {:ok, resp} =
        ExWebull.Trading.place_order(trade, "ACC-1", %{
          client_order_id: "unique-id",
          combo_type: "NORMAL",
          instrument_type: "EQUITY",
          market: "US",
          symbol: "AAPL",
          side: "BUY",
          order_type: "MARKET",
          quantity: "1",
          entrust_type: "QTY",
          time_in_force: "DAY"
        })

  ## Streaming market data (MQTT)

      {:ok, mqtt} =
        ExWebull.Mqtt.Connection.start_link(
          app_key: "ak",
          session_id: "my-session",
          subscribers: [self()]
        )

      ExWebull.MarketData.Streaming.subscribe(md, "my-session", ["AAPL"],
        sub_types: ["SNAPSHOT"]
      )

      ExWebull.Mqtt.Connection.subscribe_topic(mqtt, "snapshot")

      receive do
        {:webull_event, "snapshot", {:snapshot, snap}} -> IO.inspect(snap)
      end

  ## Streaming trade events (gRPC)

      {:ok, ev} =
        ExWebull.TradeEvents.Connection.start_link(
          app_key: "ak",
          app_secret: "sk",
          accounts: ["ACC-1"],
          subscribers: [self()]
        )

      receive do
        {:webull_trade_event, %ExWebull.TradeEvents.Event{} = e} -> IO.inspect(e)
      end

  Pass `subscribe_type: :position` (or `2`) to receive event contract
  position settlement events (`eventType: 1028`) instead of order
  events. One app key can hold only one active subscription at a time
  across the gRPC and SSE transports; a new subscribe request is
  rejected while one is active, so stop the connection before
  re-subscribing.
  The same events are also available over Server-Sent Events instead
  of gRPC — see `ExWebull.TradeEvents.SSE`, or pick the transport up
  front with `ExWebull.TradeEvents.start_link/1` and config
  `:events_transport`.

  ## Configuration

  Override endpoints via `config/config.exs`:

      config :ex_webull, :config,
        base_url: "https://api.webull.com",
        market_data_base_url: "https://broker-api.webull.com",
        broker_base_url: "https://broker-api.webull.com",
        mqtt_host: "data-api.webull.com",
        mqtt_port: 1883,
        trade_events_host: "events-api.webull.com",
        trade_events_port: 443,
        trade_events_sse_url: "https://events-api.webull.com/subscribe/sse",
        events_transport: :grpc,
        region: "US"
  """

  defdelegate new(app_key, app_secret, opts \\ []), to: ExWebull.Client, as: :new

  defdelegate new_market_data(app_key, app_secret, opts \\ []),
    to: ExWebull.Client,
    as: :new_market_data

  defdelegate new_broker(app_key, app_secret, opts \\ []),
    to: ExWebull.Client,
    as: :new_broker
end
