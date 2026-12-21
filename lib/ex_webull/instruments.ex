defmodule ExWebull.Instruments do
  @moduledoc """
  Static instrument reference data — `/trading/instruments/*`,
  `/market-data/instruments/*`, and `/market-data/fundamentals/*`.

  Contract and security definitions for every asset class, plus company
  profiles and analyst coverage. Live prices live under
  `ExWebull.MarketData.*`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  # ---- Stocks -------------------------------------------------------------

  @doc """
  Stock and ETF instruments (`GET /trading/instruments/stocks/profiles/list`).

  ## Options

    - `:symbols` — up to 100 symbols, comma-separated or a list.
    - `:category` — default `"US_STOCK"`.
    - `:status` — `"OC"` (tradable), `"CO"` (liquidate only), `"NT"`
      (non-tradable).
    - `:page_size` — default 1000.
    - `:last_instrument_id` — cursor from the previous page.
  """
  @spec stocks(client(), keyword()) :: response()
  def stocks(client, opts \\ []) do
    Request.get(client, "/trading/instruments/stocks/profiles/list",
      category: opts[:category] || "US_STOCK",
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      status: opts[:status],
      page_size: opts[:page_size],
      last_instrument_id: opts[:last_instrument_id]
    )
  end

  # ---- Options ------------------------------------------------------------

  @doc """
  Option contracts (`GET /trading/instruments/options/contracts/list`).

  Static contract data — one entry per OCC symbol, with strike,
  expiration, multiplier, exercise style, and optionally deliverables.

  ## Options

    - `:category` — default `"US_OPTION"`.
    - `:underlying_symbols` — comma-separated underlyings, or a list.
    - `:option_symbol` — a single OCC symbol, e.g. `"AAPL260619C00180000"`.
    - `:status` — `"LISTING"` (default) or `"DELISTING"`.
    - `:start_date` — exact expiration date, `yyyy-MM-dd`.
    - `:end_date` — expiration lower bound (inclusive), `yyyy-MM-dd`.
    - `:root_symbol` — series symbol, e.g. `"SPXW"`.
    - `:option_type` — `"CALL"` or `"PUT"`.
    - `:style` — `"AMERICAN"` or `"EUROPEAN"`.
    - `:strike_price_gte` / `:strike_price_lte` — strike bounds.
    - `:ppind` — Penny Program indicator.
    - `:show_deliverables` — `"TRUE"` to include the deliverables array.
    - `:page_size` — default 100, max 1000.
    - `:last_instrument_id` — cursor from the previous page.
  """
  @spec options(client(), keyword()) :: response()
  def options(client, opts \\ []) do
    Request.get(client, "/trading/instruments/options/contracts/list",
      category: opts[:category] || "US_OPTION",
      underlying_symbols: opts[:underlying_symbols] && Request.symbols(opts[:underlying_symbols]),
      option_symbol: opts[:option_symbol],
      status: opts[:status],
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      root_symbol: opts[:root_symbol],
      option_type: opts[:option_type],
      style: opts[:style],
      strike_price_gte: opts[:strike_price_gte],
      strike_price_lte: opts[:strike_price_lte],
      ppind: opts[:ppind],
      show_deliverables: opts[:show_deliverables],
      page_size: opts[:page_size],
      last_instrument_id: opts[:last_instrument_id]
    )
  end

  # ---- Full option-chain fetch ---------------------------------------------

  @max_page_size 1000

  @typedoc """
  A typed option contract, decoded from a raw API row.

    - `:symbol` — OCC symbol, e.g. `"AAPL260619C00180000"`.
    - `:option_type` — `"CALL"` or `"PUT"`.
    - `:expiry` — expiration date as `Date.t()`.
    - `:strike` — strike price as `Decimal.t()`.
    - `:multiplier`, `:style`, `:status` — passed through from the API
      row; `nil` when the API does not send the field.
  """
  @type option_contract :: %{
          symbol: String.t(),
          option_type: String.t(),
          expiry: Date.t(),
          strike: Decimal.t(),
          multiplier: term(),
          style: String.t() | nil,
          status: String.t() | nil
        }

  @doc """
  Fetch the complete option contract chain for an underlying (`GET
  /trading/instruments/options/contracts/list`).

  Like `options/2`, except this function pages through the whole result
  set and decodes every row into the `t:option_contract/0` shape. The
  `last_instrument_id` cursor is managed internally: it starts as the
  given `:last_instrument_id` (default: the first page), then becomes
  the `instrument_id` of the last row of each page. The loop stops when
  the API returns an empty page or the cursor stops advancing.

  Every filter `options/2` accepts is forwarded, so callers can narrow
  by expiry (`:start_date`, `:end_date`), strike
  (`:strike_price_gte`, `:strike_price_lte`), or call/put
  (`:option_type`) server-side.

  ## Options

    - `:category` — default `"US_OPTION"`.
    - `:option_symbol` — a single OCC symbol.
    - `:status` — `"LISTING"` (default) or `"DELISTING"`.
    - `:start_date` / `:end_date` — expiration bounds, `yyyy-MM-dd`.
    - `:root_symbol` — series symbol, e.g. `"SPXW"`.
    - `:option_type` — `"CALL"` or `"PUT"`.
    - `:style` — `"AMERICAN"` or `"EUROPEAN"`.
    - `:strike_price_gte` / `:strike_price_lte` — strike bounds.
    - `:ppind` — Penny Program indicator.
    - `:show_deliverables` — `"TRUE"` to include the deliverables array.
    - `:underlying_symbols` — ignored unless the second argument is
      `nil`, in which case this is used. A symbol or a list either way.
    - `:page_size` — defaults to `#{@max_page_size}` and is clamped to
      the API maximum of `#{@max_page_size}`.
    - `:last_instrument_id` — starting cursor; defaults to the first page.

  ## Examples

      {:ok, chain} = ExWebull.Instruments.all_option_contracts(client, "AAPL")
      ExWebull.Instruments.option_expiries(chain)
      # => [~D[2026-01-16], ~D[2026-02-20], ~D[2026-03-20]]
  """
  @spec all_option_contracts(client(), String.t() | [String.t()] | nil, keyword()) ::
          {:ok, [option_contract()]} | {:error, term()}
  def all_option_contracts(client, underlying_symbol, opts \\ []) do
    underlying = underlying_symbol || opts[:underlying_symbols]

    opts =
      opts
      |> Keyword.put(:underlying_symbols, underlying)
      |> Keyword.put(:page_size, clamp_page_size(opts[:page_size]))

    fetch_all_option_contracts(client, opts, [], opts[:last_instrument_id])
  end

  @doc """
  Sorted unique expiration dates of a chain fetched with
  `all_option_contracts/3` — the first step when navigating to a
  specific expiry, strike, or call/put.

  ## Examples

      ExWebull.Instruments.option_expiries([
        %{expiry: ~D[2026-06-19]},
        %{expiry: ~D[2026-03-20]},
        %{expiry: ~D[2026-06-19]}
      ])
      # => [~D[2026-03-20], ~D[2026-06-19]]
  """
  @spec option_expiries([option_contract()]) :: [Date.t()]
  def option_expiries(contracts) when is_list(contracts) do
    contracts
    |> Enum.flat_map(fn
      %{expiry: %Date{} = expiry} -> [expiry]
      _ -> []
    end)
    |> Enum.uniq()
    # Enum.sort/1 compares Date structs term-by-term, not by calendar
    # date, so sort with Date.compare/2 instead.
    |> Enum.sort(fn a, b -> Date.compare(a, b) != :gt end)
  end

  @doc "Alias for `option_expiries/1`."
  @spec expiries([option_contract()]) :: [Date.t()]
  def expiries(contracts), do: option_expiries(contracts)

  # ---- Option-chain internals ----------------------------------------------

  defp clamp_page_size(size) when is_integer(size) and size > 0,
    do: min(size, @max_page_size)

  defp clamp_page_size(_), do: @max_page_size

  defp fetch_all_option_contracts(client, opts, acc, cursor) do
    case options(client, Keyword.put(opts, :last_instrument_id, cursor)) do
      {:error, reason} ->
        {:error, reason}

      {:ok, []} ->
        {:ok, Enum.reverse(acc)}

      {:ok, rows} when is_list(rows) ->
        with {:ok, contracts} <- decode_option_contract_rows(rows) do
          acc = Enum.reverse(contracts, acc)
          next_cursor = last_instrument_id_from(rows)

          if next_cursor && next_cursor != cursor do
            fetch_all_option_contracts(client, opts, acc, next_cursor)
          else
            {:ok, acc}
          end
        end

      {:ok, body} ->
        {:error, {:invalid_body, body}}
    end
  end

  defp last_instrument_id_from(rows) do
    case List.last(rows) do
      %{"instrument_id" => id} -> id
      _ -> nil
    end
  end

  defp decode_option_contract_rows(rows) do
    Enum.reduce_while(rows, {:ok, []}, fn row, {:ok, acc} ->
      case decode_option_contract(row) do
        {:ok, contract} -> {:cont, {:ok, [contract | acc]}}
        {:error, reason} -> {:halt, {:error, {:invalid_contract, reason, row}}}
      end
    end)
    |> case do
      {:ok, contracts} -> {:ok, Enum.reverse(contracts)}
      {:error, _} = error -> error
    end
  end

  defp decode_option_contract(%{} = row) do
    with {:ok, symbol} <- decode_symbol(row["symbol"]),
         {:ok, option_type} <- decode_option_type(row["option_type"]),
         {:ok, expiry} <- decode_expiry(row["expiration_date"] || row["expiry_date"]),
         {:ok, strike} <- decode_strike(row["strike_price"] || row["exercise_price"]) do
      {:ok,
       %{
         symbol: symbol,
         option_type: option_type,
         expiry: expiry,
         strike: strike,
         multiplier: row["multiplier"],
         style: row["exercise_style"] || row["style"],
         status: row["status"]
       }}
    end
  end

  defp decode_option_contract(other), do: {:error, {:expected_map, other}}

  defp decode_symbol(symbol) when is_binary(symbol) and symbol != "", do: {:ok, symbol}
  defp decode_symbol(other), do: {:error, {:invalid_symbol, other}}

  defp decode_option_type(type) when is_binary(type) do
    case String.upcase(type) do
      t when t in ["CALL", "C"] -> {:ok, "CALL"}
      t when t in ["PUT", "P"] -> {:ok, "PUT"}
      _ -> {:error, {:invalid_option_type, type}}
    end
  end

  defp decode_option_type(other), do: {:error, {:invalid_option_type, other}}

  defp decode_expiry(expiry) when is_binary(expiry) do
    case Date.from_iso8601(expiry) do
      {:ok, date} -> {:ok, date}
      _ -> {:error, {:invalid_expiry, expiry}}
    end
  end

  defp decode_expiry(nil), do: {:error, :missing_expiry}
  defp decode_expiry(other), do: {:error, {:invalid_expiry, other}}

  defp decode_strike(%Decimal{} = strike), do: {:ok, strike}

  defp decode_strike(strike) when is_binary(strike) or is_integer(strike) or is_float(strike) do
    case Decimal.cast(strike) do
      {:ok, decimal} -> {:ok, decimal}
      :error -> {:error, {:invalid_strike, strike}}
    end
  end

  defp decode_strike(nil), do: {:error, :missing_strike}
  defp decode_strike(other), do: {:error, {:invalid_strike, other}}

  # ---- Futures ------------------------------------------------------------

  @doc """
  Futures contracts (`GET /trading/instruments/futures/contracts/list`).

  Either `:symbols` or `:code` must be given.

  ## Options

    - `:category` — default `"US_FUTURES"`.
    - `:symbols` — up to 100 symbols, e.g. `"SILZ5,6BM6"`.
    - `:code` — futures product codes.
    - `:status` — `"OC"` (default), `"CO"`, or `"NT"`.
  """
  @spec futures(client(), keyword()) :: response()
  def futures(client, opts \\ []) do
    Request.get(client, "/trading/instruments/futures/contracts/list",
      category: opts[:category] || "US_FUTURES",
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      code: opts[:code],
      status: opts[:status]
    )
  end

  @doc """
  Futures underlying products (`GET /trading/instruments/futures/product-codes/list`).

  ## Options

    - `:category` — default `"US_FUTURES"`.
    - `:product_class_id` — narrow to one classification group.
  """
  @spec futures_products(client(), keyword()) :: response()
  def futures_products(client, opts \\ []) do
    Request.get(client, "/trading/instruments/futures/product-codes/list",
      category: opts[:category] || "US_FUTURES",
      product_class_id: opts[:product_class_id]
    )
  end

  @doc "Futures product classes (`GET /trading/instruments/futures/product-classes/list`)."
  @spec futures_product_classes(client(), keyword()) :: response()
  def futures_product_classes(client, opts \\ []) do
    Request.get(client, "/trading/instruments/futures/product-classes/list",
      category: opts[:category] || "US_FUTURES"
    )
  end

  # ---- Crypto -------------------------------------------------------------

  @doc """
  Crypto trading pairs (`GET /trading/instruments/crypto/profiles/list`).

  ## Options

    - `:category` — default `"US_CRYPTO"`.
    - `:symbols` — up to 100 symbols.
    - `:status` — `"OC"`, `"CO"`, or `"NT"`.
    - `:page_size` — default 1000.
    - `:last_instrument_id` — cursor from the previous page.
  """
  @spec crypto(client(), keyword()) :: response()
  def crypto(client, opts \\ []) do
    Request.get(client, "/trading/instruments/crypto/profiles/list",
      category: opts[:category] || "US_CRYPTO",
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      status: opts[:status],
      page_size: opts[:page_size],
      last_instrument_id: opts[:last_instrument_id]
    )
  end

  # ---- Event contracts ----------------------------------------------------

  @doc "Event contract categories (`GET /trading/instruments/event-contracts/categories/list`)."
  @spec event_categories(client()) :: response()
  def event_categories(client),
    do: Request.get(client, "/trading/instruments/event-contracts/categories/list")

  @doc """
  Event contract series (`GET /trading/instruments/event-contracts/series/list`).

  A series is a template for recurring events, e.g. "Monthly Jobs Report".

  ## Options

    - `:category` — `"ECONOMICS"`, `"FINANCIALS"`, `"POLITICS"`,
      `"ENTERTAINMENT"`, `"SCIENCE_TECHNOLOGY"`, `"CLIMATE_WEATHER"`,
      `"TRANSPORTATION"`, `"CRYPTO"`, or `"SPORTS"`.
    - `:symbols` — up to 100 series symbols.
    - `:page_size` — default 500.
    - `:last_series_id` — cursor from the previous page.
  """
  @spec event_series(client(), keyword()) :: response()
  def event_series(client, opts \\ []) do
    Request.get(client, "/trading/instruments/event-contracts/series/list",
      category: opts[:category],
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      page_size: opts[:page_size],
      last_series_id: opts[:last_series_id]
    )
  end

  @doc """
  Events within a series (`GET /trading/instruments/event-contracts/events/list`).

  ## Options

    - `:symbols` — up to 100 event symbols.
    - `:status` — `"ACTIVE"` or `"INACTIVE"`.
  """
  @spec event_events(client(), String.t(), keyword()) :: response()
  def event_events(client, series_symbol, opts \\ []) do
    Request.get(client, "/trading/instruments/event-contracts/events/list",
      series_symbol: series_symbol,
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      status: opts[:status]
    )
  end

  @doc """
  Event contract markets (`GET /trading/instruments/event-contracts/markets/list`).

  ## Options

    - `:event_symbol` — narrow to a single event.
    - `:symbols` — up to 100 market symbols.
    - `:expiration_date_after` — filter to expirations after this date;
      defaults to today, inclusive.
    - `:page_size` — default 500.
    - `:last_instrument_id` — cursor from the previous page.
  """
  @spec event_markets(client(), String.t(), keyword()) :: response()
  def event_markets(client, series_symbol, opts \\ []) do
    Request.get(client, "/trading/instruments/event-contracts/markets/list",
      series_symbol: series_symbol,
      event_symbol: opts[:event_symbol],
      symbols: opts[:symbols] && Request.symbols(opts[:symbols]),
      expiration_date_after: opts[:expiration_date_after],
      page_size: opts[:page_size],
      last_instrument_id: opts[:last_instrument_id]
    )
  end

  @doc """
  Structured targets referenced by event contracts
  (`GET /market-data/instruments/event-contracts/structured-targets/list`).

  A structured target is a real-world entity that event contracts
  reference — a sports team, a player, and so on. Every row of the
  response carries:

    - `structured_target_id` — unique identifier (UUID), e.g.
      `"446902de-3e39-4562-b546-250a07f6d275"`.
    - `name` — name of the target, e.g. `"Providence"`.
    - `team_name` — team name, e.g. `"Friars"`.
    - `type` — type of the target, e.g. `"basketball_team"`.
    - `abbreviation` — abbreviation of the target, e.g. `"PROV"`.

  The response is `%{"data" => targets, "pagination_key" => key}`.
  Send the key back as `:pagination_key` to fetch the next page; when
  the response omits `pagination_key` you are on the last page.

  ## Options

    - `:structured_target_ids` — structured target IDs: one ID or a
      list of up to 100, joined with commas before sending. IDs that
      do not exist are ignored. May also be given positionally as the
      second argument, like the other functions in this module.
    - `:type` — type of the structured target, e.g.
      `"basketball_team"`; when omitted the API returns all types.
    - `:pagination_key` — cursor from the previous response; omit on
      the first page.

  The upstream OpenAPI definition marks all three query parameters
  optional, but this client requires at least one selector —
  `:structured_target_ids` or `:type` — because the endpoint exists to
  look up the targets a set of event contracts references, and a call
  with neither would page through every target Webull knows. A call
  with neither raises `ArgumentError`.
  """
  @spec event_structured_targets(
          client(),
          String.t() | [String.t()] | keyword(),
          keyword()
        ) :: response()
  def event_structured_targets(client, structured_target_ids_or_opts \\ [], opts \\ [])

  # The required ids may be given positionally — like the other
  # functions in this module — as a single id, a list of ids, or a
  # keyword list of options. A binary or a non-keyword list fills
  # :structured_target_ids (empty values count as absent later, in
  # fetch_structured_targets/2); a keyword list is merged, with the
  # explicit third argument winning.
  def event_structured_targets(client, structured_target_ids, opts)
      when is_binary(structured_target_ids) do
    fetch_structured_targets(
      client,
      Keyword.put(opts, :structured_target_ids, structured_target_ids)
    )
  end

  def event_structured_targets(client, structured_target_ids, opts)
      when is_list(structured_target_ids) do
    if Keyword.keyword?(structured_target_ids) do
      fetch_structured_targets(client, Keyword.merge(structured_target_ids, opts))
    else
      fetch_structured_targets(
        client,
        Keyword.put(opts, :structured_target_ids, structured_target_ids)
      )
    end
  end

  def event_structured_targets(client, _structured_target_ids, opts) do
    fetch_structured_targets(client, opts)
  end

  defp fetch_structured_targets(client, opts) do
    ids = opts[:structured_target_ids]
    type = opts[:type]

    if blank_param?(ids) && blank_param?(type) do
      raise ArgumentError, ":structured_target_ids or :type is required"
    end

    Request.get(client, "/market-data/instruments/event-contracts/structured-targets/list",
      structured_target_ids: if(blank_param?(ids), do: nil, else: Request.symbols(ids)),
      type: if(blank_param?(type), do: nil, else: type),
      pagination_key: opts[:pagination_key]
    )
  end

  @doc "Alias for `event_structured_targets/2`."
  @spec structured_targets(client(), String.t() | [String.t()] | keyword(), keyword()) ::
          response()
  def structured_targets(client, structured_target_ids_or_opts \\ [], opts \\ []) do
    event_structured_targets(client, structured_target_ids_or_opts, opts)
  end

  # `nil`, `""`, and `[]` all mean "not given" for the optional
  # structured-target selectors; normalising them to `nil` lets
  # `Request.get/3` drop the parameter instead of sending an empty
  # value.
  defp blank_param?(nil), do: true
  defp blank_param?(""), do: true
  defp blank_param?([]), do: true
  defp blank_param?(_), do: false

  # ---- Company and analyst coverage ---------------------------------------

  @doc """
  Company profile (`GET /market-data/fundamentals/company-profiles/get`).

  Business description, industry, sector, CEO, and headquarters.
  """
  @spec company_profile(client(), String.t(), keyword()) :: response()
  def company_profile(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/company-profiles/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK"
    )
  end

  @doc """
  Analyst ratings (`GET /market-data/fundamentals/analysis/ratings/get`).

  Counts of Strong Buy / Buy / Hold / Sell / Strong Sell ratings.
  """
  @spec analyst_rating(client(), String.t(), keyword()) :: response()
  def analyst_rating(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/analysis/ratings/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK"
    )
  end

  @doc """
  Analyst target prices (`GET /market-data/fundamentals/analysis/target-prices/get`).

  High, low, mean, and median targets.
  """
  @spec analyst_target_price(client(), String.t(), keyword()) :: response()
  def analyst_target_price(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/analysis/target-prices/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK"
    )
  end
end
