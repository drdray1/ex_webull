defmodule ExWebull.MarketData.Screener do
  @moduledoc """
  Ranked stock lists — `/market-data/screeners/*`.

  `:sort_by` accepts `"CHANGE_RATIO"`, `"RELATIVE_VOLUME_10D"`,
  `"MARKET_VALUE"`, `"CLOSE"`, `"PRICE"`, `"PE_TTM"`, `"HIGH"`,
  `"LOW"`, `"AMPLITUDE"`, `"TURNOVER"`, `"VOLUME"`, and — where
  relevant — `"YIELD"` and `"DIVIDEND"`. `:direction` is `"ASC"` or
  `"DESC"`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc """
  Top gainers and losers
  (`GET /market-data/screeners/gainers-losers/list`).

  Losers are the same list sorted the other way: pass
  `sort_by: "CHANGE_RATIO", direction: "ASC"`.

  ## Options

    - `:rank_type` — the change-calculation window: `"PRE_MARKET"`,
      `"AFTER_MARKET"`, `"MIN_3"`, `"MIN_5"`, `"DAY_1"` (default),
      `"DAY_5"`, `"MONTH_1"`, `"MONTH_3"`, `"WEEK_52"`.
    - `:sort_by` — default `"CHANGE_RATIO"`.
    - `:direction` — `"DESC"` (gainers, default) or `"ASC"` (losers).
    - `:page_index` — 1-based, default 1.
    - `:page_size` — default 20.
  """
  @spec gainers_losers(client(), keyword()) :: response()
  def gainers_losers(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/gainers-losers/list",
      category: opts[:category] || "US_STOCK",
      rank_type: opts[:rank_type] || "DAY_1",
      sort_by: opts[:sort_by] || "CHANGE_RATIO",
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  Most actively traded stocks
  (`GET /market-data/screeners/top-actives/list`).

  ## Options

    - `:rank_type` — the activity metric: `"VOLUME"` (default),
      `"RELATIVE_VOLUME_10D"`, `"TURNOVER"`, `"TURNOVER_RATE"`,
      `"AMPLITUDE"`.
    - `:sort_by` — secondary sort, default `"VOLUME"`.
    - `:direction`, `:page_index`, `:page_size`.
  """
  @spec top_active(client(), keyword()) :: response()
  def top_active(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/top-actives/list",
      category: opts[:category] || "US_STOCK",
      rank_type: opts[:rank_type],
      sort_by: opts[:sort_by],
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  High dividend stocks (`GET /market-data/screeners/high-dividend-ranks/list`).

  ## Options

    - `:sort_by` — default `"YIELD"`.
    - `:direction`, `:page_index`, `:page_size`.
  """
  @spec high_dividend(client(), keyword()) :: response()
  def high_dividend(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/high-dividend-ranks/list",
      category: opts[:category] || "US_STOCK",
      sort_by: opts[:sort_by],
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  52-week highs and lows (`GET /market-data/screeners/week52-high-low/list`).

  ## Options

    - `:rank_type` — `"NEW_HIGH"`, `"NEAR_HIGH"`, `"NEW_LOW"`,
      `"NEAR_LOW"`.
    - `:sort_by`, `:direction`, `:page_index`, `:page_size`.
  """
  @spec week_52_high_low(client(), keyword()) :: response()
  def week_52_high_low(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/week52-high-low/list",
      category: opts[:category] || "US_STOCK",
      rank_type: opts[:rank_type],
      sort_by: opts[:sort_by],
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  Sector overview (`GET /market-data/screeners/market-sectors/list`).

  ## Options

    - `:agg_type` — `"MARKET_VALUE"` (default) or `"VOLUME"`.
    - `:period` — `"D1"` (default), `"D5"`, `"MO1"`, `"MO3"`.
    - `:direction`, `:page_index`, `:page_size`.
  """
  @spec market_sectors(client(), keyword()) :: response()
  def market_sectors(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/market-sectors/list",
      category: opts[:category] || "US_STOCK",
      agg_type: opts[:agg_type],
      period: opts[:period],
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  Stocks within a sector
  (`GET /market-data/screeners/market-sectors/get`).

  ## Options

    - `:period` — `"D1"` (default), `"D5"`, `"MO1"`, `"MO3"`.
    - `:sort_by` — default `"CHANGE_RATIO"`.
    - `:direction`, `:page_index`, `:page_size`.
  """
  @spec market_sector_detail(client(), String.t(), keyword()) :: response()
  def market_sector_detail(client, sector_id, opts \\ []) do
    Request.get(client, "/market-data/screeners/market-sectors/get",
      sector_id: sector_id,
      category: opts[:category] || "US_STOCK",
      period: opts[:period],
      sort_by: opts[:sort_by],
      direction: opts[:direction],
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  @doc """
  Stocks with unusual trading activity
  (`GET /market-data/screeners/unusual-activities/list`).

  Raises `KeyError` when the required `:type` option is missing.

  ## Options

    - `:type` (required) — the ranking: `"MOST_ACTIVE"`,
      `"TOP_GAINERS"`, or `"TOP_LOSERS"`.
    - `:market_cap` — `"LARGE_CAP"`, `"MID_CAP"`, `"SMALL_CAP"`, or
      `"MICRO_CAP"`.
    - `:price` — `"UNDER_1"`, `"1_TO_5"`, `"5_TO_20"`, `"20_TO_100"`, or
      `"OVER_100"`.
    - `:volume` — `"OVER_100K"`, `"100K_TO_500K"`, `"500K_TO_1M"`,
      `"1M_TO_5M"`, or `"OVER_5M"`.
    - `:size` — result count, default 20.
  """
  @spec unusual_activities(client(), keyword()) :: response()
  def unusual_activities(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/unusual-activities/list",
      type: Keyword.fetch!(opts, :type),
      market_cap: opts[:market_cap],
      price: opts[:price],
      volume: opts[:volume],
      size: opts[:size]
    )
  end

  @doc """
  Fear-and-greed index for a market
  (`GET /market-data/screeners/fear-greed-indexes/get`).

  Raises `KeyError` when the required `:market_type` option is missing.

  ## Options

    - `:market_type` (required) — `"US_STOCK"`, `"US_STOCK_OPTIONS"`,
      `"US_FUTURES"`, or `"FUNDAMENTAL_STOCK"`.
    - `:start_time` / `:end_time` — UTC bound of the query window in
      `"YYYY-MM-DDTHH:MM:SSZ"` form, e.g. `"2026-01-01T00:00:00Z"`.
      Passed through as given; format them yourself.
  """
  @spec fear_greed_index(client(), keyword()) :: response()
  def fear_greed_index(client, opts \\ []) do
    Request.get(client, "/market-data/screeners/fear-greed-indexes/get",
      market_type: Keyword.fetch!(opts, :market_type),
      start_time: opts[:start_time],
      end_time: opts[:end_time]
    )
  end
end
