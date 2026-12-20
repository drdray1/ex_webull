defmodule ExWebull.Fundamentals.Financial do
  @moduledoc """
  Financial statements and ratios — `/market-data/fundamentals/*`.

  The statement functions share two options: `:type`, either `"ANNUAL"`
  or `"QUARTERLY"`, and `:count`, the number of periods (default 5,
  max 20).
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc "Income statement (`GET /market-data/fundamentals/income-statements/get`)."
  @spec income(client(), String.t(), keyword()) :: response()
  def income(client, symbol, opts \\ []),
    do: statement(client, "/market-data/fundamentals/income-statements/get", symbol, opts)

  @doc "Balance sheet (`GET /market-data/fundamentals/balance-sheets/get`)."
  @spec balance_sheet(client(), String.t(), keyword()) :: response()
  def balance_sheet(client, symbol, opts \\ []),
    do: statement(client, "/market-data/fundamentals/balance-sheets/get", symbol, opts)

  @doc "Cash flow statement (`GET /market-data/fundamentals/cash-flows/get`)."
  @spec cash_flow(client(), String.t(), keyword()) :: response()
  def cash_flow(client, symbol, opts \\ []),
    do: statement(client, "/market-data/fundamentals/cash-flows/get", symbol, opts)

  @doc """
  Key ratios (`GET /market-data/fundamentals/indicators/get`).

  ROA, ROE, EPS, net margin, debt ratio, and similar.
  """
  @spec indicators(client(), String.t(), keyword()) :: response()
  def indicators(client, symbol, opts \\ []),
    do: statement(client, "/market-data/fundamentals/indicators/get", symbol, opts)

  @doc """
  Earnings alert (`GET /market-data/fundamentals/financial-alerts/get`).

  Next report estimates compared against the same period last year.
  """
  @spec alert(client(), String.t(), keyword()) :: response()
  def alert(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/financial-alerts/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK"
    )
  end

  defp statement(client, path, symbol, opts) do
    Request.get(client, path,
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      type: opts[:type],
      count: opts[:count]
    )
  end
end
