defmodule ExWebull.Trading do
  @moduledoc """
  Order placement and query — `/trading/orders/*`.

  One set of endpoints covers every asset class. Orders are
  differentiated by `instrument_type`: `EQUITY`, `OPTION`, `FUTURES`,
  `CRYPTO`, or `EVENT`.

  ## Placing an option order

  Option orders carry an `option_strategy` and a `legs` array. See the
  strategy list in `ExWebull.Options` for what `option_strategy` accepts.

      ExWebull.Trading.place_order(client, "ACC-1", %{
        client_order_id: "my-unique-id",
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

  ## Reading option trades

  `order_history/3`, `open_orders/3`, and `order_detail/3` return combo
  orders whose `orders[].legs[]` carry full contract detail — strike,
  expiration, option type, multiplier — alongside `filled_quantity`,
  `filled_price`, `filled_time_at`, and `position_intent`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  # ---- Placement ----------------------------------------------------------

  @doc """
  Places one or more orders (`POST /trading/orders/place`).

  `new_orders` is an order map or a list of them. Pass
  `:client_combo_order_id` when `combo_type` is not `NORMAL`; the server
  generates one otherwise.

  ## Options

    - `:client_combo_order_id` — combo id; the server generates one
      when not given and `combo_type` is `NORMAL`.
    - `:support_trading_session` — trading session for every order
      that does not carry its own. U.S. stocks: `"CORE"`, `"ALL"`,
      `"NIGHT"`, or `"ALL_DAY"` (8pm ET to 8pm ET next day; limit
      orders only, no fractional shares, no short selling). U.S.
      options: `"CORE"` (the default) or `"ALL"`.
  """
  @spec place_order(client(), String.t(), map() | [map()], keyword()) :: response()
  def place_order(client, account_id, new_orders, opts \\ []) do
    Request.post(client, "/trading/orders/place", %{
      account_id: account_id,
      client_combo_order_id: Keyword.get(opts, :client_combo_order_id),
      new_orders:
        put_support_trading_session(
          List.wrap(new_orders),
          opts[:support_trading_session]
        )
    })
  end

  @doc """
  Previews orders before placement (`POST /trading/orders/preview`).

  Returns estimated amount and cost. Not supported for crypto.

  ## Options

    - `:client_combo_order_id` — combo id for non-`NORMAL` orders.
    - `:support_trading_session` — trading session for every order
      that does not carry its own. U.S. stocks: `"CORE"`, `"ALL"`,
      `"NIGHT"`, or `"ALL_DAY"` (8pm ET to 8pm ET next day; limit
      orders only, no fractional shares, no short selling). U.S.
      options: `"CORE"` (the default) or `"ALL"`.
  """
  @spec preview_order(client(), String.t(), map() | [map()], keyword()) :: response()
  def preview_order(client, account_id, new_orders, opts \\ []) do
    Request.post(client, "/trading/orders/preview", %{
      account_id: account_id,
      client_combo_order_id: Keyword.get(opts, :client_combo_order_id),
      new_orders:
        put_support_trading_session(
          List.wrap(new_orders),
          opts[:support_trading_session]
        )
    })
  end

  @doc """
  Submits up to 50 orders at once (`POST /trading/orders/batch-place`).

  Stocks only, and not enabled for all accounts.

  ## Options

    - `:support_trading_session` — trading session for every order
      that does not carry its own. U.S. stocks: `"CORE"`, `"ALL"`,
      `"NIGHT"`, or `"ALL_DAY"` (8pm ET to 8pm ET next day; limit
      orders only, no fractional shares, no short selling). U.S.
      options: `"CORE"` (the default) or `"ALL"`.
  """
  @spec batch_place_orders(client(), String.t(), [map()], keyword()) :: response()
  def batch_place_orders(client, account_id, batch_orders, opts \\ []) do
    Request.post(client, "/trading/orders/batch-place", %{
      account_id: account_id,
      batch_orders:
        put_support_trading_session(List.wrap(batch_orders), opts[:support_trading_session])
    })
  end

  # `support_trading_session` is a per-order field in the v3 schema, so
  # the opt is applied to each order that does not already carry it —
  # under either atom or string keys. Omitted leaves orders untouched.
  defp put_support_trading_session(orders, nil), do: orders

  defp put_support_trading_session(orders, session) do
    Enum.map(orders, fn order ->
      if Map.has_key?(order, :support_trading_session) or
           Map.has_key?(order, "support_trading_session") do
        order
      else
        Map.put(order, :support_trading_session, session)
      end
    end)
  end

  @doc """
  Modifies open orders (`POST /trading/orders/replace`).

  Equities, options, and futures. Not supported for crypto.
  """
  @spec replace_order(client(), String.t(), map() | [map()]) :: response()
  def replace_order(client, account_id, modify_orders) do
    Request.post(client, "/trading/orders/replace", %{
      account_id: account_id,
      modify_orders: List.wrap(modify_orders)
    })
  end

  @doc "Cancels an order by client order id (`POST /trading/orders/cancel`)."
  @spec cancel_order(client(), String.t(), String.t()) :: response()
  def cancel_order(client, account_id, client_order_id) do
    Request.post(client, "/trading/orders/cancel", %{
      account_id: account_id,
      client_order_id: client_order_id
    })
  end

  # ---- Query --------------------------------------------------------------

  @doc """
  Order history (`GET /trading/orders/historical-orders/list`).

  Defaults to the last 7 days. Group orders are returned together, so a
  page may contain more than `:page_size` orders.

  ## Options

    - `:start_date` / `:end_date` — `yyyy-MM-dd`. The earliest available
      start date is `2018-05-21`.
    - `:page_size` — default 10, max 100.
    - `:last_client_order_id` — cursor from the previous page.
  """
  @spec order_history(client(), String.t(), keyword()) :: response()
  def order_history(client, account_id, opts \\ []) do
    Request.get(client, "/trading/orders/historical-orders/list",
      account_id: account_id,
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      page_size: opts[:page_size],
      last_client_order_id: opts[:last_client_order_id]
    )
  end

  @doc """
  Pending orders (`GET /trading/orders/open-orders/list`).

  May lag behind real time; use `order_detail/3` for the current status
  of a specific order.

  ## Options

    - `:page_size` — default 10, max 100.
    - `:last_client_order_id` — cursor from the previous page.
  """
  @spec open_orders(client(), String.t(), keyword()) :: response()
  def open_orders(client, account_id, opts \\ []) do
    Request.get(client, "/trading/orders/open-orders/list",
      account_id: account_id,
      page_size: opts[:page_size],
      last_client_order_id: opts[:last_client_order_id]
    )
  end

  @doc "Order detail by client order id (`GET /trading/orders/get`)."
  @spec order_detail(client(), String.t(), String.t()) :: response()
  def order_detail(client, account_id, client_order_id) do
    Request.get(client, "/trading/orders/get",
      account_id: account_id,
      client_order_id: client_order_id
    )
  end

  @doc """
  Account activity records (`GET /trading/activities/cash-activities/list`).

  The settlement-side ledger — trades, commissions, fees, journals,
  interest — for reconciling against what `order_history/3` reports.

  ## Options

    - `:activity_types` — one of `"TRADE"`, `"DEPOSIT"`, `"WITHDRAW"`,
      `"FEES"`, `"JOURNAL"`, `"INTERESTS"`, `"EC_STATEMENT"`.
    - `:start_time` / `:end_time` — ISO8601 UTC,
      `yyyy-MM-dd'T'HH:mm:ss.SSS'Z'`. Defaults to the last 7 days.
    - `:page_size` — default 10, range 1–200.
    - `:last_activity_id` — cursor from the previous page.
  """
  @spec activities(client(), String.t(), keyword()) :: response()
  def activities(client, account_id, opts \\ []) do
    Request.get(client, "/trading/activities/cash-activities/list",
      account_id: account_id,
      activity_types: opts[:activity_types],
      start_time: opts[:start_time],
      end_time: opts[:end_time],
      page_size: opts[:page_size],
      last_activity_id: opts[:last_activity_id]
    )
  end
end
