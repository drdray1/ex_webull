defmodule ExWebull.MarketData.Stock do
  @moduledoc """
  Stock and ETF market data — `/market-data/stocks/*`.

  Requires a market-data client:

      md = ExWebull.Client.new_market_data("app_key", "app_secret")
      {:ok, snap} = ExWebull.MarketData.Stock.snapshot(md, ["AAPL", "TSLA"])

  `:category` defaults to `"US_STOCK"` throughout; pass `"US_ETF"` for
  ETFs. Trading sessions are `"PRE"`, `"RTH"`, `"ATH"`, and `"OVN"`.

  ## Lookback windows

  The bars endpoints bound how far back a request may reach:

    - daily-and-above timespans (`"D"`, `"W"`, `"M"`, `"Y"`) — 1,825
      days (5 years) back
    - intraday timespans (`"M1"`–`"M240"`) — 180 days back
    - every response holds at most `:count` bars (default 200, max
      1200; `"M1"` up to 1650)

  Requests that look further back than the window fail server-side with
  HTTP 417 `ILLEGAL_PARAMETER`. `window_start/1` reports a timespan's
  window floor, `bars/4` and `batch_bars/4` clamp older `:start_time` /
  `:end_time` values up to it instead of failing, and `bars_history/4`
  pages backward to fill a whole window beyond the per-request `:count`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @daily_timespans ["D", "W", "M", "Y"]
  @intraday_timespans ["M1", "M5", "M15", "M30", "M60", "M120", "M240"]
  @day_ms 86_400_000
  @daily_lookback_days 1825
  @intraday_lookback_days 180
  @default_history_count 1200
  @m1_max_count 1650
  @default_max_pages 100
  @default_trading_sessions "PRE,RTH,ATH,OVN"

  @doc """
  Returns the oldest timestamp (epoch milliseconds) permitted by the
  lookback window for `timespan`, measured from `now_ms` (defaults to
  now): 1,825 days back for daily-and-above timespans (`"D"`, `"W"`,
  `"M"`, `"Y"`), 180 days back for intraday ones (`"M1"`–`"M240"`).

  Returns `nil` for timespans with no known window, such as footprint
  seconds (`"S5"`, `"S15"`). Requests older than this floor are rejected
  with HTTP 417 `ILLEGAL_PARAMETER`; `bars/4`, `batch_bars/4`, and
  `bars_history/4` clamp or stop at it.
  """
  @spec window_start(String.t(), integer()) :: integer() | nil
  def window_start(timespan, now_ms \\ System.system_time(:millisecond)) do
    lookback_ms =
      cond do
        timespan in @daily_timespans -> @daily_lookback_days * @day_ms
        timespan in @intraday_timespans -> @intraday_lookback_days * @day_ms
        true -> nil
      end

    if lookback_ms, do: now_ms - lookback_ms
  end

  @doc """
  Real-time snapshots (`GET /market-data/stocks/snapshots/list`).

  `symbols` is a symbol or list of up to 100.

  ## Options

    - `:category` — default `"US_STOCK"`.
    - `:extend_hour_required` — include pre-market and after-hours data.
    - `:overnight_required` — include the overnight session.
  """
  @spec snapshot(client(), String.t() | [String.t()], keyword()) :: response()
  def snapshot(client, symbols, opts \\ []) do
    Request.get(client, "/market-data/stocks/snapshots/list",
      symbols: Request.symbols(symbols),
      category: opts[:category] || "US_STOCK",
      extend_hour_required: opts[:extend_hour_required],
      overnight_required: opts[:overnight_required]
    )
  end

  @doc """
  Bid/ask depth (`GET /market-data/stocks/depths/list`).

  ## Options

    - `:category` — default `"US_STOCK"`.
    - `:depth` — `"L1"` for one level, `"L2"` for ten (default).
    - `:overnight_required` — include overnight trading data.
  """
  @spec quotes(client(), String.t(), keyword()) :: response()
  def quotes(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/stocks/depths/list",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      depth: opts[:depth],
      overnight_required: opts[:overnight_required]
    )
  end

  @doc """
  Tick-by-tick trades (`GET /market-data/stocks/ticks/list`).

  Sorted newest first. The v3 endpoint requires `symbol`, `category`,
  `count`, and `trading_sessions`; this client sends all four, with
  `:count` defaulting to 30 and `:trading_sessions` defaulting to every
  session (`"PRE"`, `"RTH"`, `"ATH"`, `"OVN"`) so the call is always
  valid.

  ## Options

    - `:category` — default `"US_STOCK"`.
    - `:count` — default 30, max 1000.
    - `:trading_sessions` — comma-separated sessions, or a list;
      defaults to all sessions. An empty list also falls back to the
      default, since the v3 endpoint requires the parameter.
  """
  @spec tick(client(), String.t(), keyword()) :: response()
  def tick(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/stocks/ticks/list",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      count: opts[:count] || 30,
      trading_sessions: tick_sessions(opts[:trading_sessions])
    )
  end

  # `trading_sessions` is required by the v3 endpoint, and an empty list
  # normalises to nil (Request.symbols/1), which would drop the parameter
  # — fall back to the default so the call is always valid.
  defp tick_sessions(nil), do: @default_trading_sessions
  defp tick_sessions([]), do: @default_trading_sessions
  defp tick_sessions(sessions), do: Request.symbols(sessions)

  @doc """
  Historical bars for one symbol (`POST /market-data/stocks/bars/list`).

  Posts a JSON body with the required `symbols`, `category`, and
  `timespan` fields — the same endpoint `batch_bars/4` uses.

  `timespan` is one of `"M1"`, `"M5"`, `"M15"`, `"M30"`, `"M60"`,
  `"M120"`, `"M240"`, `"D"`, `"W"`, `"M"`, `"Y"`. Daily and above are
  forward-adjusted; minute bars are unadjusted. Bar records carry time,
  OHLC, and volume — there is no VWAP field, so derive it from intraday
  bars (e.g. `"M5"`/`"M15"`) when needed.

  ## Options

    - `:category` — default `"US_STOCK"`.
    - `:count` — default 200, max 1200 (M1 supports 1650).
    - `:real_time_required` — include the in-progress bar.
    - `:trading_sessions` — comma-separated sessions, or a list.
    - `:start_time` / `:end_time` — epoch milliseconds. Values older
      than the lookback window are clamped up to its start
      (`window_start/1`): 1,825 days back for `"D"`, `"W"`, `"M"`,
      `"Y"`, 180 days back for intraday timespans. Server-side, older
      values earn HTTP 417 `ILLEGAL_PARAMETER`.
    - `:adjust_type` — price-adjustment mode for the returned bars:
      `"NO_ADJ"`, `"PRE_ADJ"` (forward), or `"AFTER_ADJ"` (backward);
      omitted when not given.

  For a full window rather than the most recent `:count` bars, use
  `bars_history/4`.
  """
  @spec bars(client(), String.t(), String.t(), keyword()) :: response()
  def bars(client, symbol, timespan, opts \\ []) do
    windowed = clamp_window(timespan, opts)

    Request.post(client, "/market-data/stocks/bars/list", %{
      symbols: List.wrap(symbol),
      category: windowed[:category] || "US_STOCK",
      timespan: timespan,
      count: windowed[:count],
      real_time_required: windowed[:real_time_required],
      trading_sessions:
        windowed[:trading_sessions] && Request.symbols(windowed[:trading_sessions]),
      start_time: windowed[:start_time],
      end_time: windowed[:end_time],
      adjust_type: windowed[:adjust_type]
    })
  end

  @doc """
  Historical bars for up to 20 symbols (`POST
  /market-data/stocks/bars/list`, the same endpoint `bars/4` posts to).

  Same options as `bars/4`, including the lookback-window clamping of
  `:start_time` / `:end_time`.
  """
  @spec batch_bars(client(), [String.t()], String.t(), keyword()) :: response()
  def batch_bars(client, symbols, timespan, opts \\ []) do
    windowed = clamp_window(timespan, opts)

    Request.post(client, "/market-data/stocks/bars/list", %{
      symbols: List.wrap(symbols),
      category: windowed[:category] || "US_STOCK",
      timespan: timespan,
      count: windowed[:count],
      real_time_required: windowed[:real_time_required],
      trading_sessions:
        windowed[:trading_sessions] && Request.symbols(windowed[:trading_sessions]),
      start_time: windowed[:start_time],
      end_time: windowed[:end_time],
      adjust_type: windowed[:adjust_type]
    })
  end

  @doc """
  Fetches the full reachable history for one symbol by paging backward
  through the `timespan` lookback window.

  Each `bars/4` response holds at most `:count` bars (default 1200, max
  1200 — `"M1"` up to 1650) and a full window can span more (1,825 days
  of daily bars is over 1,200), so this helper pages: it takes the most
  recent bars first, then requests again with `:end_time` moved to one
  millisecond before the oldest bar received, and `:start_time` pinned
  to the window floor. Paging stops on a short or empty page, when the
  window floor is reached, on a bar whose `time` cannot be parsed, or
  after `:max_pages` requests (default 100).

  Accepts the same `:category`, `:real_time_required`, and
  `:trading_sessions` options as `bars/4`, plus:

    - `:count` — bars per request (default 1200).
    - `:max_pages` — maximum number of requests (default 100).
    - `:start_time` / `:end_time` — applied as with `bars/4`; an
      explicit `:end_time` seeds the first cursor.

  Returns `{:ok, bars}` — newest first, the order the API returns —
  with duplicate bars (same `time`) removed, or the first error tuple.
  History older than the window (1,825 days for daily timespans) is not
  served by the bars endpoints.

      {:ok, daily} = ExWebull.MarketData.Stock.bars_history(md, "AAPL", "D")
  """
  @spec bars_history(client(), String.t(), String.t(), keyword()) :: response()
  def bars_history(client, symbol, timespan, opts \\ []) do
    base =
      opts
      |> Keyword.take([:category, :real_time_required, :trading_sessions, :start_time])
      |> put_new(:start_time, window_start(timespan))

    count = min(opts[:count] || @default_history_count, max_count(timespan))
    max_pages = opts[:max_pages] || @default_max_pages

    case page_back(client, symbol, timespan, base, count, max_pages, opts[:end_time], []) do
      {:error, _} = error -> error
      {:ok, pages} -> {:ok, dedupe(pages |> Enum.reverse() |> Enum.flat_map(& &1))}
    end
  end

  defp page_back(client, symbol, timespan, base, count, pages_left, end_time, acc) do
    page_opts =
      base
      |> Keyword.put(:count, count)
      |> maybe_put_end_time(end_time)

    case bars(client, symbol, timespan, page_opts) do
      {:error, _} = error ->
        error

      {:ok, body} ->
        page = extract_bars(body)
        acc = [page | acc]
        oldest = oldest_time(page)

        if continue_paging?(page, count, pages_left, oldest, timespan) do
          page_back(client, symbol, timespan, base, count, pages_left - 1, oldest - 1, acc)
        else
          {:ok, acc}
        end
    end
  end

  defp maybe_put_end_time(opts, nil), do: opts
  defp maybe_put_end_time(opts, end_time), do: Keyword.put(opts, :end_time, end_time)

  defp put_new(opts, key, value), do: Keyword.put_new(opts, key, value)

  defp continue_paging?(page, count, pages_left, oldest, timespan) do
    # Stop on a short or empty page, once :max_pages is spent, when bar
    # times cannot be parsed, or when the oldest bar has reached the
    # window floor — there is nothing older left to fetch.
    floor = window_start(timespan)

    page != [] &&
      length(page) == count &&
      pages_left > 1 &&
      oldest != nil &&
      (is_nil(floor) || oldest > floor)
  end

  defp max_count("M1"), do: @m1_max_count
  defp max_count(_timespan), do: 1200

  defp extract_bars(%{"result" => results}) when is_list(results) do
    Enum.flat_map(results, fn
      %{"result" => inner} when is_list(inner) -> inner
      other -> [other]
    end)
  end

  defp extract_bars(bars) when is_list(bars), do: bars
  defp extract_bars(_other), do: []

  defp oldest_time(page) do
    page
    |> Enum.map(&bar_time/1)
    |> Enum.reject(&is_nil/1)
    |> Enum.min(fn -> nil end)
  end

  # Keep the first occurrence of each bar time — the newest data seen.
  defp dedupe(bars) do
    {rev, _seen} =
      Enum.reduce(bars, {[], MapSet.new()}, fn bar, {rev, seen} ->
        key = bar_time_marker(bar)

        if MapSet.member?(seen, key) do
          {rev, seen}
        else
          {[bar | rev], MapSet.put(seen, key)}
        end
      end)

    Enum.reverse(rev)
  end

  defp bar_time_marker(%{"time" => time}), do: to_time_ms(time)
  defp bar_time_marker(bar), do: {:no_time, :erlang.phash2(bar)}

  defp bar_time(%{"time" => time}), do: to_time_ms(time)
  defp bar_time(_bar), do: nil

  defp to_time_ms(time) when is_integer(time), do: time

  defp to_time_ms(time) when is_binary(time) do
    case Integer.parse(time) do
      {ms, ""} ->
        ms

      _other ->
        parse_iso8601(time)
    end
  end

  defp to_time_ms(_time), do: nil

  defp parse_iso8601(time) do
    case DateTime.from_iso8601(time) do
      {:ok, datetime, _offset} ->
        DateTime.to_unix(datetime, :millisecond)

      _error ->
        # Webull renders some offsets without the colon the ISO8601
        # parser requires ("+0000" instead of "+00:00").
        normalized = Regex.replace(~r/([+-]\d{2})(\d{2})$/, time, "\\1:\\2")

        if normalized == time do
          nil
        else
          case DateTime.from_iso8601(normalized) do
            {:ok, datetime, _offset} -> DateTime.to_unix(datetime, :millisecond)
            _error -> nil
          end
        end
    end
  end

  # Clamps :start_time / :end_time up to the lookback window floor so
  # the server does not reject the request with 417 ILLEGAL_PARAMETER.
  defp clamp_window(timespan, opts) do
    case window_start(timespan) do
      nil ->
        opts

      floor ->
        Enum.reduce([:start_time, :end_time], opts, fn key, acc ->
          case Keyword.fetch(acc, key) do
            {:ok, value} when is_integer(value) and value < floor -> Keyword.put(acc, key, floor)
            _other -> acc
          end
        end)
    end
  end

  @doc """
  Order-flow footprint (`GET /market-data/stocks/footprints/list`).

  `timespan` is one of `"S5"`, `"S15"`, `"M1"`, `"M5"`, `"M30"`.

  ## Options

    - `:category` — default `"US_STOCK"`.
    - `:count` — default 200, max 1200.
    - `:real_time_required` — include the in-progress bar.
    - `:trading_sessions` — `"PRE"`, `"RTH"`, `"ATH"` (no `"OVN"`).
  """
  @spec footprint(client(), String.t() | [String.t()], String.t(), keyword()) :: response()
  def footprint(client, symbols, timespan, opts \\ []) do
    Request.get(client, "/market-data/stocks/footprints/list",
      symbols: Request.symbols(symbols),
      category: opts[:category] || "US_STOCK",
      timespan: timespan,
      count: opts[:count],
      real_time_required: opts[:real_time_required],
      trading_sessions: opts[:trading_sessions] && Request.symbols(opts[:trading_sessions])
    )
  end

  @doc """
  NOII snapshot (`GET /market-data/stocks/noii-snapshots/list`).

  Net Order Imbalance Indicator, published by NASDAQ during the opening
  and closing auctions. `imbalance_action_type` is `"PRE_OPEN"` or
  `"PRE_CLOSE"`.
  """
  @spec noii_snapshot(client(), String.t(), String.t(), keyword()) :: response()
  def noii_snapshot(client, symbol, imbalance_action_type, opts \\ []) do
    Request.get(client, "/market-data/stocks/noii-snapshots/list",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      imbalance_action_type: imbalance_action_type
    )
  end

  @doc """
  NOII bars (`GET /market-data/stocks/noii-bars/list`).

  `imbalance_action_type` is `"PRE_OPEN"` or `"PRE_CLOSE"`.
  """
  @spec noii_bars(client(), String.t(), String.t(), keyword()) :: response()
  def noii_bars(client, symbol, imbalance_action_type, opts \\ []) do
    Request.get(client, "/market-data/stocks/noii-bars/list",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      imbalance_action_type: imbalance_action_type
    )
  end
end
