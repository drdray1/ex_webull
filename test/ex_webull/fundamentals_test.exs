defmodule ExWebull.FundamentalsTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.Fundamentals.{Financial, Fund, Stock}

  setup do
    stub = :"fundamentals_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  defp expect_path(stub, path, extra \\ %{}) do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == path
      q = URI.decode_query(conn.query_string)
      assert q["symbol"] == "AAPL"
      assert q["category"] == "US_STOCK"
      for {k, v} <- extra, do: assert(q[k] == v)
      Req.Test.json(conn, %{})
    end)
  end

  test "stock fundamentals hit their paths", %{stub: stub, client: client} do
    expect_path(stub, "/market-data/fundamentals/capital-flows/get", %{"count" => "3"})
    Stock.capital_flow(client, "AAPL", count: 3)

    expect_path(stub, "/market-data/fundamentals/dividend-calendars/list")
    Stock.dividend_calendar(client, "AAPL")

    expect_path(stub, "/market-data/fundamentals/earnings-calendars/list")
    Stock.earnings_calendar(client, "AAPL")

    expect_path(stub, "/market-data/fundamentals/filings/list")
    Stock.filings(client, "AAPL")

    expect_path(stub, "/market-data/fundamentals/forecast-eps/get")
    Stock.forecast_eps(client, "AAPL")

    expect_path(stub, "/market-data/fundamentals/industry-comparisons/get", %{
      "sort_by" => "PE_TTM"
    })

    Stock.industry_comparison(client, "AAPL", sort_by: "PE_TTM")
  end

  test "financial statements forward type and count", %{stub: stub, client: client} do
    for {fun, path} <- [
          {:income, "/market-data/fundamentals/income-statements/get"},
          {:balance_sheet, "/market-data/fundamentals/balance-sheets/get"},
          {:cash_flow, "/market-data/fundamentals/cash-flows/get"},
          {:indicators, "/market-data/fundamentals/indicators/get"}
        ] do
      expect_path(stub, path, %{"type" => "ANNUAL", "count" => "10"})
      apply(Financial, fun, [client, "AAPL", [type: "ANNUAL", count: 10]])
    end
  end

  test "financial alert takes no statement options", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/financial-alerts/get"
      refute Map.has_key?(query(conn), "type")
      Req.Test.json(conn, %{})
    end)

    Financial.alert(client, "AAPL")
  end

  test "fund endpoints hit their paths", %{stub: stub, client: client} do
    for {fun, path} <- [
          {:brief, "/market-data/fundamentals/fund-brief/get"},
          {:performance, "/market-data/fundamentals/fund-performances/get"},
          {:holdings, "/market-data/fundamentals/fund-holdings/get"},
          {:allocation, "/market-data/fundamentals/fund-allocations/get"},
          {:rating, "/market-data/fundamentals/fund-ratings/get"},
          {:splits, "/market-data/fundamentals/fund-splits/get"},
          {:files, "/market-data/fundamentals/fund-files/get"}
        ] do
      expect_path(stub, path)
      apply(Fund, fun, [client, "AAPL"])
    end
  end

  test "fund net_value/3 and dividends/3 page", %{stub: stub, client: client} do
    expect_path(stub, "/market-data/fundamentals/fund-net-values/get", %{
      "last_date" => "2026-01-01",
      "count" => "20"
    })

    Fund.net_value(client, "AAPL", last_date: "2026-01-01", count: 20)

    expect_path(stub, "/market-data/fundamentals/fund-dividends/get", %{
      "page_index" => "2",
      "page_size" => "20"
    })

    Fund.dividends(client, "AAPL", page_index: 2, page_size: 20)
  end

  test "statements and fund pages apply defaults when opts are omitted", %{
    stub: stub,
    client: client
  } do
    calls = [
      {"/market-data/fundamentals/income-statements/get",
       fn -> Financial.income(client, "AAPL") end},
      {"/market-data/fundamentals/balance-sheets/get",
       fn -> Financial.balance_sheet(client, "AAPL") end},
      {"/market-data/fundamentals/cash-flows/get", fn -> Financial.cash_flow(client, "AAPL") end},
      {"/market-data/fundamentals/indicators/get",
       fn -> Financial.indicators(client, "AAPL") end},
      {"/market-data/fundamentals/fund-net-values/get", fn -> Fund.net_value(client, "AAPL") end},
      {"/market-data/fundamentals/fund-dividends/get", fn -> Fund.dividends(client, "AAPL") end},
      {"/market-data/fundamentals/capital-flows/get",
       fn -> Stock.capital_flow(client, "AAPL") end},
      {"/market-data/fundamentals/industry-comparisons/get",
       fn -> Stock.industry_comparison(client, "AAPL") end}
    ]

    for {path, call} <- calls do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path
        q = URI.decode_query(conn.query_string)
        assert q == %{"symbol" => "AAPL", "category" => "US_STOCK"}
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = call.()
    end
  end
end
