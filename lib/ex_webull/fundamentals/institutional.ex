defmodule ExWebull.Fundamentals.Institutional do
  @moduledoc """
  Institutional ownership flows and the macro calendar —
  `/market-data/fundamentals/*`.

  Endpoints added in the 2026-09-20 doc update: institutions
  searchable by keyword, their reported holdings and period-over-period
  changes, insider transactions and holdings, and the economic
  calendar.

  Institutions and insiders are addressed by CIK. Date options are
  `YYYYMMDD` strings and are passed through unchanged. The list
  endpoints that page return a `pagination_key` in the response body —
  send it back as the `:pagination_key` option for the next page, the
  same cursor pattern as `:last_client_order_id` in
  `ExWebull.Trading.order_history/3`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc """
  Institutions matching a keyword
  (`GET /market-data/fundamentals/institutions/list`).

  Searches institutional holders — asset managers and the like — by
  name keyword; each hit carries its CIK, the id the other endpoints
  in this module take as `:institution` or `:insider_cik`.

  ## Options

    - `:keyword` (required) — search keyword, e.g. `"Vanguard"`.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec institutions(client(), keyword()) :: response()
  def institutions(client, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/institutions/list",
      keyword: require_param!(opts[:keyword], :keyword),
      pagination_key: opts[:pagination_key]
    )
  end

  @doc """
  An institution's reported holdings
  (`GET /market-data/fundamentals/institutions/holdings/list`).

  Holdings from the latest quarterly report of one institution (CIK),
  optionally narrowed to a single position.

  ## Options

    - `:institution` — institution CIK.
    - `:ticker` — narrow the report to one holding.
    - `:report_date` — reporting period as `YYYYMMDD`; defaults to the
      latest report.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec institution_holdings(client(), keyword()) :: response()
  def institution_holdings(client, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/institutions/holdings/list",
      institution: opts[:institution],
      ticker: opts[:ticker],
      report_date: opts[:report_date],
      pagination_key: opts[:pagination_key]
    )
  end

  @doc """
  Changes since the previous report
  (`GET /market-data/fundamentals/institutions/holding-changes/list`).

  Positions an institution (CIK) added, trimmed, or opened and closed
  between consecutive reports, optionally narrowed to one ticker.

  ## Options

    - `:institution` — institution CIK.
    - `:ticker` — narrow the comparison to one holding.
    - `:report_date` — reporting period as `YYYYMMDD`; defaults to the
      latest report.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec institution_holding_changes(client(), keyword()) :: response()
  def institution_holding_changes(client, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/institutions/holding-changes/list",
      institution: opts[:institution],
      ticker: opts[:ticker],
      report_date: opts[:report_date],
      pagination_key: opts[:pagination_key]
    )
  end

  @doc """
  Insider transaction records
  (`GET /market-data/fundamentals/insider-transactions/list`).

  ## Options

    - `:ticker` — the issuer's ticker.
    - `:insider_cik` — insider CIK.
    - `:relationship` — the insider's relationship to the company,
      e.g. `"DIRECTOR"`.
    - `:transaction_type` — one of `"P"` purchase, `"S"` sale, `"A"`
      grant, `"M"` exercise, or `"G"` gift.
    - `:start_date` / `:end_date` — transaction-date window as
      `YYYYMMDD` strings.
    - `:pagination_key` — cursor from the previous response; omit for
      the first page.
  """
  @spec insider_transactions(client(), keyword()) :: response()
  def insider_transactions(client, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/insider-transactions/list",
      ticker: opts[:ticker],
      insider_cik: opts[:insider_cik],
      relationship: opts[:relationship],
      transaction_type: opts[:transaction_type],
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      pagination_key: opts[:pagination_key]
    )
  end

  @doc """
  An insider's current holdings
  (`GET /market-data/fundamentals/insider-holdings/get`).

  The API requires at least one selector — "Either Insider CIK or
  Ticker must be provided" — so a call with neither raises
  `ArgumentError` before anything goes out.

  ## Options

    - `:insider_cik` — insider CIK.
    - `:ticker` — issuer ticker; holdings for insiders of that issuer.
  """
  @spec insider_holdings(client(), keyword()) :: response()
  def insider_holdings(client, opts \\ []) do
    insider_cik = opts[:insider_cik]
    ticker = opts[:ticker]

    unless present?(insider_cik) || present?(ticker) do
      raise ArgumentError,
            "insider_holdings/2 requires :insider_cik or :ticker " <>
              "(at least one — the API rejects calls with neither)"
    end

    Request.get(client, "/market-data/fundamentals/insider-holdings/get",
      insider_cik: insider_cik,
      ticker: ticker
    )
  end

  @doc """
  Macroeconomic events
  (`GET /market-data/fundamentals/economic-calendars/list`).

  Scheduled indicator releases — CPI, payrolls, rate decisions — and
  their expected market impact.

  ## Options

    - `:start_date` / `:end_date` — event-date window as `YYYYMMDD`
      strings.
    - `:countries` — ISO 3166-1 alpha-2 codes, e.g. `"US"`; a list is
      joined with commas.
    - `:impact_levels` — expected impact, one or more of `"HIGH"`,
      `"MEDIUM"`, `"LOW"`; a list is joined with commas.
  """
  @spec economic_calendar(client(), keyword()) :: response()
  def economic_calendar(client, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/economic-calendars/list",
      start_date: opts[:start_date],
      end_date: opts[:end_date],
      countries: opts[:countries] && Request.symbols(opts[:countries]),
      impact_levels: opts[:impact_levels] && Request.symbols(opts[:impact_levels])
    )
  end

  # Required query parameters raise before the request goes out, the
  # same contract as the private helper in ExWebull.Trading: a
  # non-empty binary passes through; anything else is a clear
  # ArgumentError naming the missing option.
  defp require_param!(value, _key) when is_binary(value) and value != "", do: value
  defp require_param!(_value, key), do: raise(ArgumentError, "#{inspect(key)} is required")

  # Treats nil and the empty string as absent, matching compact/1's
  # treatment of nil on the wire.
  defp present?(value), do: is_binary(value) and value != ""
end
