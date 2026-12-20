defmodule ExWebull.Fundamentals.Fund do
  @moduledoc """
  Mutual fund and ETF data — `/market-data/fundamentals/*`.

  `:category` is `"US_STOCK"` throughout — funds are addressed by their
  ticker.
  """

  alias ExWebull.Request

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc """
  Fund brief (`GET /market-data/fundamentals/fund-brief/get`).

  Investment objective and managers.
  """
  @spec brief(client(), String.t(), keyword()) :: response()
  def brief(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-brief/get", symbol, opts)

  @doc """
  Performance (`GET /market-data/fundamentals/fund-performances/get`).

  Returns over multiple horizons.
  """
  @spec performance(client(), String.t(), keyword()) :: response()
  def performance(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-performances/get", symbol, opts)

  @doc "Top 10 holdings (`GET /market-data/fundamentals/fund-holdings/get`)."
  @spec holdings(client(), String.t(), keyword()) :: response()
  def holdings(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-holdings/get", symbol, opts)

  @doc "Asset allocation (`GET /market-data/fundamentals/fund-allocations/get`)."
  @spec allocation(client(), String.t(), keyword()) :: response()
  def allocation(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-allocations/get", symbol, opts)

  @doc "Rating history (`GET /market-data/fundamentals/fund-ratings/get`)."
  @spec rating(client(), String.t(), keyword()) :: response()
  def rating(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-ratings/get", symbol, opts)

  @doc "Split history (`GET /market-data/fundamentals/fund-splits/get`)."
  @spec splits(client(), String.t(), keyword()) :: response()
  def splits(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-splits/get", symbol, opts)

  @doc "Documents and files (`GET /market-data/fundamentals/fund-files/get`)."
  @spec files(client(), String.t(), keyword()) :: response()
  def files(client, symbol, opts \\ []),
    do: simple(client, "/market-data/fundamentals/fund-files/get", symbol, opts)

  @doc """
  Net asset value history (`GET /market-data/fundamentals/fund-net-values/get`).

  ## Options

    - `:last_date` — cursor for paging back through history.
    - `:count` — default 5, max 20.
  """
  @spec net_value(client(), String.t(), keyword()) :: response()
  def net_value(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/fund-net-values/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      last_date: opts[:last_date],
      count: opts[:count]
    )
  end

  @doc """
  Dividend history (`GET /market-data/fundamentals/fund-dividends/get`).

  ## Options

    - `:page_index` — 1-based, default 1.
    - `:page_size` — default 10, max 20.
  """
  @spec dividends(client(), String.t(), keyword()) :: response()
  def dividends(client, symbol, opts \\ []) do
    Request.get(client, "/market-data/fundamentals/fund-dividends/get",
      symbol: symbol,
      category: opts[:category] || "US_STOCK",
      page_index: opts[:page_index],
      page_size: opts[:page_size]
    )
  end

  defp simple(client, path, symbol, opts) do
    Request.get(client, path, symbol: symbol, category: opts[:category] || "US_STOCK")
  end
end
