# ExWebull

An Elixir client for the [Webull OpenAPI](https://developer.webull.com/apis/docs/).

Covers the current (`x-version: v3`) API surface:

- **Trading** — unified order placement, preview, replace, cancel, and
  batch place across equities, options, futures, crypto, and event
  contracts; order history, open orders, order detail, the settlement
  activity ledger, and ACATS/crypto transfer activities.
- **Accounts** — account list, balances, and positions with cost
  basis and option legs.
- **Instruments** — stock, option contract, futures, crypto, and event
  contract reference data, plus company profiles and analyst coverage.
- **Market data** — snapshots, quotes, ticks, bars, and footprint for
  every asset class; NOII, screeners, watchlists, and news (keyword
  search, stock news, article detail, and summaries).
- **Fundamentals** — financial statements, indicators, calendars,
  filings, capital flow, and fund data, plus institutional and insider
  activity and the economic calendar.
- **Community** — community posts and comments, hot-ticker rankings,
  and the signed-in user's own post list.
- **Streaming** — MQTT market data with protobuf decoding, and gRPC
  trade and position events with JSON-decoded payloads.

All signed requests use Webull's HMAC-SHA256 scheme by default — the
legacy HMAC-SHA1 scheme stays available through the `:signature_algorithm`
client option. The SHA256 scheme is verified against the worked example
in the signature docs; the legacy scheme against the Python-SDK
reference vectors.

## Installation

```elixir
def deps do
  [
    {:ex_webull, "~> 0.2.0"}
  ]
end
```

## Three clients

Trading, market data, and the Broker API are served from different
hosts, so build one client for each:

```elixir
trade  = ExWebull.Client.new("app_key", "app_secret")
md     = ExWebull.Client.new_market_data("app_key", "app_secret")
broker = ExWebull.Client.new_broker("app_key", "app_secret")
```

If your account has Two-Factor Authentication enabled, create a token,
verify the SMS code in the Webull app within 5 minutes, then pass it to
the client:

```elixir
{:ok, %{"token" => token}} = ExWebull.Token.create(trade)
{:ok, %{"status" => "NORMAL"}} = ExWebull.Token.check(trade, token)

trade = ExWebull.Client.new("app_key", "app_secret", access_token: token)
```

Store and reuse a valid token — it stays good until 15 consecutive days
without an API call.

## Quick start

### Trading

```elixir
{:ok, accounts} = ExWebull.Account.list(trade)
{:ok, balance}  = ExWebull.Assets.balance(trade, "ACC-1")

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

ExWebull.Trading.cancel_order(trade, "ACC-1", resp["client_order_id"])
```

### Options

Options go through the same order endpoints, with `instrument_type:
"OPTION"`, an `option_strategy`, and a `legs` array. Multi-leg
strategies — `VERTICAL`, `IRON_CONDOR`, `COVERED_STOCK`, and the rest —
are just more legs.

```elixir
ExWebull.Trading.place_order(trade, "ACC-1", %{
  client_order_id: "unique-id",
  combo_type: "NORMAL",
  instrument_type: "OPTION",
  option_strategy: "SINGLE",
  market: "US",
  symbol: "AAPL",
  side: "BUY",
  order_type: "LIMIT",
  limit_price: "11.25",
  quantity: "1",
  entrust_type: "QTY",
  time_in_force: "DAY",
  legs: [
    %{
      side: "BUY",
      quantity: "1",
      symbol: "AAPL",
      strike_price: "220.00",
      option_expire_date: "2026-06-19",
      instrument_type: "OPTION",
      option_type: "CALL",
      market: "US"
    }
  ]
})
```

### Reading options trades

Order queries return combo orders whose `orders[].legs[]` carry full
contract detail:

```elixir
{:ok, combos} =
  ExWebull.Trading.order_history(trade, "ACC-1",
    start_date: "2026-01-01", end_date: "2026-01-31", page_size: 100
  )

for combo <- combos,
    order <- combo["orders"],
    order["instrument_type"] == "OPTION",
    leg <- order["legs"] do
  IO.puts("""
  #{order["position_intent"]} #{leg["quantity"]}x \
  #{leg["symbol"]} #{leg["option_expire_date"]} \
  #{leg["strike_price"]}#{String.first(leg["option_type"])} \
  @ #{order["filled_price"]} (#{order["filled_time_at"]})
  """)
end

# Open positions, with strategy and legs
{:ok, positions} = ExWebull.Assets.positions(trade, "ACC-1")

# Settlement ledger — fills, commissions, fees — to reconcile against
{:ok, activities} =
  ExWebull.Trading.activities(trade, "ACC-1", activity_types: "TRADE")

# ACATS / crypto transfer records, newest first; one record per
# physical transfer, grouped by "acats_associated_number" for ACATS
{:ok, transfers} =
  ExWebull.Trading.transfer_activities(trade, account_id: "ACC-1", direction: "INCOMING")

# Static contract data for enrichment
{:ok, contracts} =
  ExWebull.Instruments.options(trade, option_symbol: "AAPL260619C00180000")

# Or fetch the whole chain in one call — typed rows (Date expiry,
# Decimal strike) and expiry navigation
{:ok, chain} = ExWebull.Instruments.all_option_contracts(trade, "AAPL")

ExWebull.Instruments.option_expiries(chain)
# => [~D[2026-01-16], ~D[2026-02-20], ~D[2026-03-20]]
```

### Broker API (FD / Omni-Sub)

The Broker API surface — master data, instruments, assets, and
order queries — lives on its own host family and behind the same
signing:

```elixir
broker = ExWebull.Client.new_broker("app_key", "app_secret")

{:ok, enums} = ExWebull.Broker.enums(broker, data_type: "ORDER_TYPE")
{:ok, balances} = ExWebull.Broker.balances(broker, account_id: "ACC-1")
{:ok, orders} = ExWebull.Broker.open_orders(broker, account_id: "ACC-1")
```

Sandbox is a config change:
`broker_base_url: "https://broker-api.sandbox.webull.com"`. Order
queries are tight — the Trading API equivalents allow 2 requests per 2
seconds in Production — so treat them accordingly. Reads only; order
writes, funding, and the broker-specific tiers are not covered.

### Market data

```elixir
alias ExWebull.MarketData

{:ok, snap}  = MarketData.Stock.snapshot(md, ["AAPL", "TSLA"])
{:ok, bars}  = MarketData.Stock.bars(md, "AAPL", "D", count: 30)
{:ok, greek} = MarketData.Option.snapshot(md, "AAPL260619C00180000")
{:ok, top}   = MarketData.Screener.top_active(md, rank_type: "TURNOVER")
{:ok, fin}   = ExWebull.Fundamentals.Financial.income(md, "AAPL", type: "ANNUAL")
{:ok, hot}   = ExWebull.Community.stock_rankings(md)
```

The bars endpoints look back at most 1,825 days for daily timespans
and 180 days for intraday ones, and cap each response at `:count`
bars. Older `:start_time` / `:end_time` values are clamped to the
window instead of failing with HTTP 417, and
`MarketData.Stock.bars_history/4` pages backward to fill the whole
window:

```elixir
{:ok, daily} = MarketData.Stock.bars_history(md, "AAPL", "D")
```

### Streaming market data (MQTT)

Pick a `session_id`, connect, then tell Webull what to push:

```elixir
{:ok, mqtt} =
  ExWebull.Mqtt.Connection.start_link(
    app_key: "ak", session_id: "my-session", subscribers: [self()]
  )

ExWebull.MarketData.Streaming.subscribe(md, "my-session", ["AAPL"],
  sub_types: ["SNAPSHOT"]
)

ExWebull.Mqtt.Connection.subscribe_topic(mqtt, "snapshot")

receive do
  {:webull_event, "snapshot", {:snapshot, snap}} -> IO.inspect(snap)
end
```

Topics are `quote`, `snapshot`, `tick`, their `event-` variants for
event contracts, plus `notice` and `echo`. Each app key allows 5
concurrent connections, and subscriptions are not restored automatically
after a reconnect.

### Trade events (gRPC or SSE)

```elixir
{:ok, ev} =
  ExWebull.TradeEvents.Connection.start_link(
    app_key: "ak", app_secret: "sk",
    accounts: ["ACC-1"], subscribers: [self()]
  )

receive do
  {:webull_trade_event, %ExWebull.TradeEvents.Event{} = e} -> IO.inspect(e)
end
```

Pass `subscribe_type: :position` (or `2`) to subscribe to event
contract position settlement events (`eventType: 1028` frames) instead
of order events. One app key can hold only one active subscription at
a time, across the gRPC and SSE transports: a new subscribe request is
rejected while one is active — stop the connection, then re-subscribe.
Trade and position events are also available over Server-Sent Events
(`POST https://events-api.webull.com/subscribe/sse`) instead of gRPC.
`ExWebull.TradeEvents.SSE` exposes the same client API and delivers
the same `{:webull_trade_event, %ExWebull.TradeEvents.Event{}}`
messages; `subscribeType: 2` selects position events. Pick a transport
up front with `ExWebull.TradeEvents.start_link/1` — the `:transport`
option or `:events_transport` config selects `:grpc` (the default) or
`:sse`:

```elixir
{:ok, ev} =
  ExWebull.TradeEvents.start_link(
    app_key: "ak", app_secret: "sk",
    accounts: ["ACC-1"], subscribers: [self()],
    transport: :sse
  )
```

One active subscription per app key is allowed across both transports
combined. As with the gRPC channel, reconnecting is the caller's
job: when the SSE stream closes the process exits normally and a
supervisor restarts it.

## Configuration

```elixir
# config/config.exs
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
  region: "US",
  signature_algorithm: "HMAC-SHA256",
  timeout: 30_000
```

`signature_algorithm` selects the request signing scheme for every
client: `"HMAC-SHA256"` (the default) or the legacy `"HMAC-SHA1"`. A
per-client `:signature_algorithm` option passed to `ExWebull.Client.new/3`
wins over this default.

`timeout` is the per-request receive timeout in milliseconds (default
30_000); a per-client `:receive_timeout` option still wins. The client
retries transient failures up to 3 times with exponential backoff, so a
dead endpoint can hold a call for roughly `4 × timeout` — lower it when
your caller runs under a tighter budget.

## Error Handling

Every endpoint funnels its result through `ExWebull.Client.handle_response/1`,
so failures arrive as tagged tuples with the response body exposed:

| Shape | Meaning |
|---|---|
| `{:error, {:unauthorized, body}}` | HTTP 401 — bad app key/secret or expired access token |
| `{:error, {:forbidden, body}}` | HTTP 403; market-data entitlement failures carry `%{"error_code" => "MARKET_DATA_NOT_SUBSCRIBED"}` |
| `{:error, {:not_found, body}}` | HTTP 404 |
| `{:error, {:rate_limited, body}}` | HTTP 429 |
| `{:error, {:api_error, status, body}}` | any other 4xx/5xx |
| `{:error, {:connection_error, reason}}` | the request never got an answer (DNS, TCP, TLS, timeout) |

## Scope

`ExWebull.Broker` covers the first increment of the Broker API
(master data, instruments, assets, cash activities, order queries).
The rest of the Broker surface — order writes (place/replace/cancel),
funding (bank linking, transfers, deposits, withdrawals, dividends,
journals), fees/credits, agreements, forms, documents, event push — is
not covered and targets brokerage partners with separate credentials,
as does the Display Solution market-data tier and account opening.

## Status

HTTP modules are tested with `Req.Test`, protobuf messages by
round-trip tests, and the MQTT and gRPC connections against mocked
transports covering connect, stream consumption, error frames, and
teardown. Neither transport is exercised against live Webull servers.

`mix test --cover` enforces a minimum of 86%; the suite currently runs
at 93.0%.

## License

MIT.
