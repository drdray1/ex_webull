defmodule ExWebull.News do
  @moduledoc """
  News endpoints — keyword search, stock news, article detail, and
  LLM-generated summaries over `/market-data/news/*`.

  The list endpoints page with a cursor: a response carries
  `pagination_key` while more pages remain. Send it back as the
  `:pagination_key` option for the next page — the same pattern as
  `:last_client_order_id` in `ExWebull.Trading.order_history/3`.

  `summary/3` is rate limited to 10 calls per minute per user.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  # ---- Search --------------------------------------------------------------

  @doc """
  Search US market news by keyword
  (`GET /market-data/news/search/list`).

      ExWebull.News.search(md, "Starlink")

  The second argument is the search keyword; it may also be given as
  the `:query` option. The response is
  `%{"keyword" => ..., "data" => [...], "pagination_key" => key}`;
  when `pagination_key` is absent you are on the last page.

  ## Options

    - `:query` (required) — search keyword, max 100 characters. May
      also be given positionally as the second argument.
    - `:start_date` / `:end_date` — search window as `YYYYMMDD`
      strings; the API defaults to the last 7 days when omitted.
    - `:size` — results per page, 1–100; default 20. Forwarded only
      when given.
    - `:sort` — `"RELEVANCE"` or `"PUBLICATION_TIME"`.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec search(client(), String.t() | keyword(), keyword()) :: response()
  def search(client, query_or_opts \\ [], opts \\ []) do
    opts =
      []
      |> merge_slot(:query, query_or_opts)
      |> merge_slot(:query, opts)

    Request.get(client, "/market-data/news/search/list",
      query: require_param!(opts[:query], :query),
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      size: opts[:size],
      sort: opts[:sort],
      pagination_key: opts[:pagination_key]
    )
  end

  @doc "Alias for `search/3`."
  @spec search_news(client(), String.t() | keyword(), keyword()) :: response()
  def search_news(client, query_or_opts \\ [], opts \\ []) do
    search(client, query_or_opts, opts)
  end

  # ---- Stock news ----------------------------------------------------------

  @doc """
  News related to one stock
  (`GET /market-data/news/stock-news/list`).

      ExWebull.News.stock_news(md, "TSLA")

  The second argument is the ticker; it may also be given as the
  `:ticker` option. The response is
  `%{"symbol" => ..., "data" => [...], "pagination_key" => key}`;
  when `pagination_key` is absent you are on the last page.

  ## Options

    - `:ticker` (required) — stock symbol, e.g. `"TSLA"`. May also be
      given positionally as the second argument.
    - `:size` — results per page; default 20. Forwarded only when
      given.
    - `:sort` — `"RELEVANCE"` or `"PUBLICATION_TIME"`.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec stock_news(client(), String.t() | keyword(), keyword()) :: response()
  def stock_news(client, ticker_or_opts \\ [], opts \\ []) do
    opts =
      []
      |> merge_slot(:ticker, ticker_or_opts)
      |> merge_slot(:ticker, opts)

    Request.get(client, "/market-data/news/stock-news/list",
      ticker: require_param!(opts[:ticker], :ticker),
      size: opts[:size],
      sort: opts[:sort],
      pagination_key: opts[:pagination_key]
    )
  end

  # ---- Article detail --------------------------------------------------------

  @doc """
  Full content of one news article
  (`GET /market-data/news/detail/get`).

      ExWebull.News.detail(md, "20261008-001")

  Returns the article — title, summary, content, author, publish
  time, source, related symbols, and URL. The id comes from
  `search/3` or `stock_news/3`; it may also be given as the `:news_id`
  option.

  ## Options

    - `:news_id` (required) — news id from the list endpoints. May
      also be given positionally as the second argument.
  """
  @spec detail(client(), String.t() | keyword()) :: response()
  def detail(client, news_id_or_opts \\ []) do
    opts = merge_slot([], :news_id, news_id_or_opts)

    Request.get(client, "/market-data/news/detail/get",
      news_id: require_param!(opts[:news_id], :news_id)
    )
  end

  @doc "Alias for `detail/2`."
  @spec news_detail(client(), String.t() | keyword()) :: response()
  def news_detail(client, news_id_or_opts \\ []) do
    detail(client, news_id_or_opts)
  end

  # ---- Summaries -------------------------------------------------------------

  @doc """
  Summarises news for a set of symbols (`POST /market-data/news/summaries/get`).

  `category_symbols` is a list of `%{category: ..., symbols: [...]}`
  maps.

      ExWebull.News.summary(md, [%{category: "US_STOCK", symbols: ["AAPL"]}])

  ## Options

    - `:lang` — currently only `"en"`.
  """
  @spec summary(client(), map() | [map()], keyword()) :: response()
  def summary(client, category_symbols, opts \\ []) do
    Request.post(client, "/market-data/news/summaries/get", %{
      category_symbols: List.wrap(category_symbols),
      lang: opts[:lang]
    })
  end

  # The required parameter may be given positionally — like the rest of
  # this codebase's endpoint modules — or as an option key. A non-empty
  # binary fills `key`, a keyword list is merged as-is, and anything
  # else is ignored here so `require_param!/2` can report it as missing.
  defp merge_slot(acc, _key, value) when value in [nil, ""], do: acc
  defp merge_slot(acc, key, value) when is_binary(value), do: Keyword.put(acc, key, value)
  defp merge_slot(acc, _key, value) when is_list(value), do: Keyword.merge(value, acc)
  defp merge_slot(acc, _key, _value), do: acc

  # Required query parameters raise before the request goes out: a
  # non-empty binary passes through; anything else is a clear
  # ArgumentError naming the missing option.
  defp require_param!(value, _key) when is_binary(value) and value != "", do: value
  defp require_param!(_value, key), do: raise(ArgumentError, "#{inspect(key)} is required")
end
