defmodule ExWebull.MarketData.Crypto do
  @moduledoc """
  Crypto market data — `/market-data/crypto/*`.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc """
  Real-time snapshots (`GET /market-data/crypto/snapshots/list`).

  `symbols` is a symbol or list of up to 20.
  """
  @spec snapshot(client(), String.t() | [String.t()], keyword()) :: response()
  def snapshot(client, symbols, opts \\ []) do
    Request.get(client, "/market-data/crypto/snapshots/list",
      symbols: Request.symbols(symbols),
      category: opts[:category] || "US_CRYPTO"
    )
  end

  @doc """
  Historical bars (`GET /market-data/crypto/bars/list`).

  `symbols` is a symbol or list of up to 20. Daily and above are
  forward-adjusted; minute bars are unadjusted.

  ## Options

    - `:count` — default 200, range 1–1200.
    - `:real_time_required` — include the in-progress bar.
    - `:start_time` / `:end_time` — epoch milliseconds bounding the
      returned bars; omitted when not given.
  """
  @spec bars(client(), String.t() | [String.t()], String.t(), keyword()) :: response()
  def bars(client, symbols, timespan, opts \\ []) do
    Request.get(client, "/market-data/crypto/bars/list",
      symbols: Request.symbols(symbols),
      category: opts[:category] || "US_CRYPTO",
      timespan: timespan,
      count: opts[:count],
      real_time_required: opts[:real_time_required],
      start_time: opts[:start_time],
      end_time: opts[:end_time]
    )
  end
end
