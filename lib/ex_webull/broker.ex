defmodule ExWebull.Broker do
  @moduledoc """
  Broker API (FD / Omni-Sub) — the `/broker/*` surface.

  The Broker API is a separate product family on the Data API host
  family, with the same request signing as the rest of the API. Build a
  client pointed at the Broker host with
  `ExWebull.Client.new_broker/3`:

      broker = ExWebull.Client.new_broker("app_key", "app_secret")

      {:ok, balances} = ExWebull.Broker.balances(broker, account_id: "ACC-1")
      {:ok, orders} = ExWebull.Broker.open_orders(broker, account_id: "ACC-1")

  ## Hosts

  - Production: `https://broker-api.webull.com` — the default; see
    `ExWebull.Client.broker_base_url/0`.
  - Sandbox: `https://broker-api.sandbox.webull.com` — point the
    `:broker_base_url` config at it:

        config :ex_webull, :config,
          broker_base_url: "https://broker-api.sandbox.webull.com"

  ## Calling conventions

  Every function takes a keyword list of parameters and returns
  `{:ok, body}` / `{:error, reason}` like the rest of this library.
  Options set to `nil` are dropped before the request goes out; a
  missing required option raises `ArgumentError`. All parameters go in
  one keyword list — `:account_id` and friends are options, not
  positional arguments:

      ExWebull.Broker.balances(account_id: "ACC-1")

      # raises ArgumentError — :client_order_id or :order_id is required
      ExWebull.Broker.order_detail(account_id: "ACC-1")

  A leading client built with `ExWebull.Client.new_broker/3` (or any
  other `Req.Request`) is accepted too:

      ExWebull.Broker.balances(broker, account_id: "ACC-1")

  Or omit the client entirely and the module builds one pointed at
  `:broker_base_url`, picking up any `:app_key`, `:app_secret`,
  `:access_token`, `:plug`, or `:receive_timeout` option you pass
  for it — meant for keyless sandbox experiments and tests.

  A list of `:symbols` is normalised to the comma-separated form the
  API expects (`["AAPL", "MSFT"]` -> `"AAPL,MSFT"`), matching
  `ExWebull.Request.symbols/1`.

  ## Rate limits

  The docs' rate-limits page has no Broker API section. The Trading API
  equivalents — open orders, order history, executions — allow 2
  requests per 2 seconds in Production; treat all Broker order queries
  (`open_orders/2`, `order_detail/2`, `historical_orders/2`,
  `executions/2`) as similarly tight.
  """

  alias ExWebull.Client
  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}
  @type broker_opts :: keyword()

  # ---- Master data ----------------------------------------------------------

  @doc """
  The enum dictionary (`GET /broker/master-data/enums/list`).

  ## Options

    - `:data_type` (**required**) — one of `"ORDER_TYPE"`,
      `"EFFECTIVE_TIME_TYPE"`, `"ORDER_STATUS"`, `"TRIGGER_TYPE"`,
      `"EX_DURATION_TYPE"`, `"EXECUTION_REPORT_TYPE"`,
      `"CASH_ACTIVITY_TYPE"`, `"CORPORATE_ACTION_TYPE"`,
      `"TRANSFER_ACTIVITY_STATUS"`, `"TRANSFER_DIRECTION"`,
      `"TRANSFER_METHOD"`, `"ACATS_TRANSFER_TYPE"`.
    - `:parent_code` — restrict the listing to the values under one
      parent of another enum.
  """
  @spec enums(client() | broker_opts(), broker_opts()) :: response()
  def enums(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/master-data/enums/list",
      data_type: fetch!(opts, :data_type, "enums"),
      parent_code: opts[:parent_code]
    )
  end

  @doc """
  Trading calendar for a market and instrument type
  (`GET /broker/master-data/trading-calendars/list`).

  ## Options

    - `:market` (**required**) — `"US"` is the only value the API
      documents today.
    - `:instrument_type` (**required**) — `"STOCK"` or `"ETF"`.
    - `:year` (**required**) — e.g. `2026`.
    - `:exchange` — at most 3 characters.
    - `:start_month` / `:end_month` — 1–12; bound the returned range.
  """
  @spec trading_calendars(client() | broker_opts(), broker_opts()) :: response()
  def trading_calendars(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/master-data/trading-calendars/list",
      market: fetch!(opts, :market, "trading_calendars"),
      instrument_type: fetch!(opts, :instrument_type, "trading_calendars"),
      year: fetch!(opts, :year, "trading_calendars"),
      exchange: opts[:exchange],
      start_month: opts[:start_month],
      end_month: opts[:end_month]
    )
  end

  # ---- Instruments ----------------------------------------------------------

  @doc """
  Stock profiles (`GET /broker/instruments/stocks/profiles/list`).

  ## Options

    - `:symbols` (**required**) — one symbol or a list of them, joined
      into the comma-separated form the API expects; at most 100.
    - `:category` — `"US_STOCK"`.
    - `:sub_category` — `"CORP"`, `"ETP"`, `"RIGHT"`, or `"FUND"`.
    - `:status` — `"VALID"` or `"INVALID"`.
    - `:pagination_key` — cursor from the previous page (see
      `"NextPageKey"` in the response).
  """
  @spec stock_profiles(client() | broker_opts(), broker_opts()) :: response()
  def stock_profiles(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/instruments/stocks/profiles/list",
      symbols: require_symbols!(opts),
      category: opts[:category],
      sub_category: opts[:sub_category],
      status: opts[:status],
      pagination_key: opts[:pagination_key]
    )
  end

  @doc """
  One corporate action (`GET /broker/instruments/stocks/corporate-actions/get`).

  ## Options

    - `:event_id` (**required**) — the corporate-event identifier
      returned by `cash_activities/2` and the corporate-action feeds.
  """
  @spec corporate_action(client() | broker_opts(), broker_opts()) :: response()
  def corporate_action(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/instruments/stocks/corporate-actions/get",
      event_id: fetch!(opts, :event_id, "corporate_action")
    )
  end

  # ---- Assets and activities -------------------------------------------------

  @doc """
  Account asset summary (`GET /broker/assets/summaries/get`).

  ## Options

    - `:account_id` (**required**).
  """
  @spec asset_summary(client() | broker_opts(), broker_opts()) :: response()
  def asset_summary(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/assets/summaries/get",
      account_id: fetch!(opts, :account_id, "asset_summary")
    )
  end

  @doc """
  Broker account balances (`GET /broker/assets/balances/get`).

  The Broker-side counterpart of `ExWebull.Assets.balance/2` — same
  account, different product surface, response shaped by the Broker
  service.

  ## Options

    - `:account_id` (**required**).
  """
  @spec balances(client() | broker_opts(), broker_opts()) :: response()
  def balances(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/assets/balances/get",
      account_id: fetch!(opts, :account_id, "balances")
    )
  end

  @doc """
  Broker account positions (`GET /broker/assets/positions/list`).

  ## Options

    - `:account_id` (**required**).
  """
  @spec positions(client() | broker_opts(), broker_opts()) :: response()
  def positions(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/assets/positions/list",
      account_id: fetch!(opts, :account_id, "positions")
    )
  end

  @doc """
  Cash-activity ledger (`GET /broker/activities/cash-activities/list`).

  ## Options

    - `:account_id` (**required**).
    - `:activity_types` — comma-separated values of the
      `CASH_ACTIVITY_TYPE` enum (see `enums/2`); `"TRADE"`,
      `"DEPOSIT"`, `"WITHDRAW"`, `"FEES"`, `"JOURNAL"`, and
      `"INTERESTS"` are the documented set.
    - `:start_time` / `:end_time` — `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`.
    - `:pagination_key` — cursor from the previous page.
  """
  @spec cash_activities(client() | broker_opts(), broker_opts()) :: response()
  def cash_activities(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/activities/cash-activities/list",
      account_id: fetch!(opts, :account_id, "cash_activities"),
      activity_types: opts[:activity_types],
      start_time: opts[:start_time],
      end_time: opts[:end_time],
      pagination_key: opts[:pagination_key]
    )
  end

  # ---- Order queries ---------------------------------------------------------
  #
  # The docs' rate-limits page has no Broker API section; the Trading API
  # equivalents are 2 requests per 2 seconds in Production. Treat all of
  # these as similarly tight.

  @doc """
  Open (working) orders (`GET /broker/orders/open-orders/list`).

  Rate-limited — see the module's "Rate limits" section.

  ## Options

    - `:account_id` (**required**).
    - `:pagination_key` — cursor from the previous page.
    - `:page_size`.
  """
  @spec open_orders(client() | broker_opts(), broker_opts()) :: response()
  def open_orders(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/orders/open-orders/list",
      account_id: fetch!(opts, :account_id, "open_orders"),
      pagination_key: opts[:pagination_key],
      page_size: opts[:page_size]
    )
  end

  @doc """
  One order (`GET /broker/orders/get`).

  Rate-limited — see the module's "Rate limits" section.

  ## Options

    - `:account_id` (**required**).
    - `:client_order_id` / `:order_id` — **at least one required**;
      passing neither raises `ArgumentError`. When both are present
      both are forwarded.
  """
  @spec order_detail(client() | broker_opts(), broker_opts()) :: response()
  def order_detail(client, opts \\ []) do
    {client, opts} = prepare(client, opts)
    account_id = fetch!(opts, :account_id, "order_detail")

    client_order_id = opts[:client_order_id]
    order_id = opts[:order_id]

    if is_nil(client_order_id) and is_nil(order_id) do
      raise ArgumentError,
            "ExWebull.Broker.order_detail/2 requires either :client_order_id or :order_id"
    end

    Request.get(client, "/broker/orders/get",
      account_id: account_id,
      client_order_id: client_order_id,
      order_id: order_id
    )
  end

  @doc """
  Filled and expired historical orders
  (`GET /broker/orders/historical-orders/list`).

  Rate-limited — see the module's "Rate limits" section.

  ## Options

    - `:account_id` (**required**).
    - `:start_date` / `:end_date` — `YYYYMMDD`, e.g. `"20260101"`.
    - `:pagination_key` — cursor from the previous page.
    - `:page_size`.
  """
  @spec historical_orders(client() | broker_opts(), broker_opts()) :: response()
  def historical_orders(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/orders/historical-orders/list",
      account_id: fetch!(opts, :account_id, "historical_orders"),
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      pagination_key: opts[:pagination_key],
      page_size: opts[:page_size]
    )
  end

  @doc """
  Order executions (`GET /broker/orders/executions/list`).

  Rate-limited — see the module's "Rate limits" section.

  ## Options

    - `:account_id` (**required**).
    - `:client_order_id` — narrow to one order.
    - `:start_date` / `:end_date` — `YYYYMMDD`, e.g. `"20260101"`.
    - `:pagination_key` — cursor from the previous page.
    - `:page_size`.
  """
  @spec executions(client() | broker_opts(), broker_opts()) :: response()
  def executions(client, opts \\ []) do
    {client, opts} = prepare(client, opts)

    Request.get(client, "/broker/orders/executions/list",
      account_id: fetch!(opts, :account_id, "executions"),
      client_order_id: opts[:client_order_id],
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      pagination_key: opts[:pagination_key],
      page_size: opts[:page_size]
    )
  end

  # ---- Internals ------------------------------------------------------------

  # Accepts either the two-argument (`client, opts`) form used everywhere
  # else in this library, or a bare options list that builds the default
  # client — see the moduledoc.
  defp prepare(%Req.Request{} = client, opts), do: {client, opts}

  defp prepare(opts, []) when is_list(opts) do
    {
      Client.new_broker(
        opts[:app_key],
        opts[:app_secret],
        Keyword.take(opts, [:access_token, :plug, :receive_timeout])
      ),
      opts
    }
  end

  defp fetch!(opts, key, fun) do
    case opts[key] do
      nil ->
        raise ArgumentError, "ExWebull.Broker.#{fun}/2 requires the #{inspect(key)} option"

      value ->
        value
    end
  end

  defp require_symbols!(opts) do
    case opts[:symbols] do
      nil -> raise ArgumentError, "ExWebull.Broker.stock_profiles/2 requires the :symbols option"
      [] -> raise ArgumentError, "ExWebull.Broker.stock_profiles/2 requires the :symbols option"
      symbols -> Request.symbols(symbols)
    end
  end
end
