defmodule ExWebull.Fundamentals.InstitutionalTest do
  # Async: plain Req.Test stubs per setup, no global Mimic patches.
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.Fundamentals.Institutional

  setup do
    stub = :"institutional_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string || "")

  test "institutions/2 lists institutions for a keyword", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/market-data/fundamentals/institutions/list"
      assert query(conn) == %{"keyword" => "Vanguard"}

      Req.Test.json(conn, %{
        "data" => [%{"institution" => "0000102974", "name" => "Vanguard Group"}],
        "pagination_key" => "KEY-2"
      })
    end)

    assert {:ok, %{"pagination_key" => "KEY-2"}} =
             Institutional.institutions(client, keyword: "Vanguard")
  end

  test "institutions/2 forwards the pagination key and returns the raw page", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/institutions/list"
      assert query(conn) == %{"keyword" => "Vanguard", "pagination_key" => "KEY-1"}
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             Institutional.institutions(client, keyword: "Vanguard", pagination_key: "KEY-1")
  end

  test "institutions/2 raises a clear error when :keyword is missing", %{client: client} do
    assert_raise ArgumentError, ~r/keyword/, fn -> Institutional.institutions(client) end

    assert_raise ArgumentError, ~r/keyword/, fn ->
      Institutional.institutions(client, pagination_key: "KEY-1")
    end

    assert_raise ArgumentError, ~r/keyword/, fn ->
      Institutional.institutions(client, keyword: "")
    end

    # Malformed values raise instead of being coerced, like the
    # transfer endpoints in ExWebull.Trading.
    assert_raise ArgumentError, ~r/keyword/, fn ->
      Institutional.institutions(client, keyword: 12_345)
    end
  end

  test "institution_holdings/2 forwards every documented filter", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/institutions/holdings/list"

      assert query(conn) == %{
               "institution" => "0000320193",
               "ticker" => "AAPL",
               "report_date" => "20250630",
               "pagination_key" => "KEY-1"
             }

      Req.Test.json(conn, %{"data" => [], "pagination_key" => "KEY-2"})
    end)

    assert {:ok, %{"pagination_key" => "KEY-2"}} =
             Institutional.institution_holdings(client,
               institution: "0000320193",
               ticker: "AAPL",
               report_date: "20250630",
               pagination_key: "KEY-1"
             )
  end

  test "institution_holdings/2 omits unset options entirely", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/institutions/holdings/list"
      assert conn.query_string == "institution=0000320193"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.institution_holdings(client, institution: "0000320193")
  end

  test "institution_holding_changes/2 sends exactly the documented params", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"

      assert conn.request_path == "/market-data/fundamentals/institutions/holding-changes/list"

      # Exact query string: the three documented params and nothing else.
      assert conn.query_string ==
               "institution=0000320193&report_date=20250630&pagination_key=KEY-1"

      Req.Test.json(conn, %{"data" => [], "pagination_key" => "KEY-2"})
    end)

    assert {:ok, %{"pagination_key" => "KEY-2"}} =
             Institutional.institution_holding_changes(client,
               institution: "0000320193",
               report_date: "20250630",
               pagination_key: "KEY-1"
             )
  end

  test "institution_holding_changes/2 needs no params at all", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/institutions/holding-changes/list"
      assert query(conn) == %{}
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.institution_holding_changes(client)
  end

  test "insider_transactions/2 forwards every documented filter", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/insider-transactions/list"

      assert query(conn) == %{
               "ticker" => "AAPL",
               "insider_cik" => "0001214128",
               "relationship" => "DIRECTOR",
               "transaction_type" => "P",
               "start_date" => "20250101",
               "end_date" => "20250630",
               "pagination_key" => "KEY-1"
             }

      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} =
             Institutional.insider_transactions(client,
               ticker: "AAPL",
               insider_cik: "0001214128",
               relationship: "DIRECTOR",
               transaction_type: "P",
               start_date: "20250101",
               end_date: "20250630",
               pagination_key: "KEY-1"
             )
  end

  test "insider_transactions/2 forwards each transaction type unchanged", %{
    stub: stub,
    client: client
  } do
    for type <- ["P", "S", "A", "M", "G"] do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/fundamentals/insider-transactions/list"
        assert query(conn) == %{"ticker" => "AAPL", "transaction_type" => type}
        Req.Test.json(conn, %{"data" => []})
      end)

      assert {:ok, _} =
               Institutional.insider_transactions(client, ticker: "AAPL", transaction_type: type)
    end
  end

  test "insider_transactions/2 sends no params when none are set", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/insider-transactions/list"
      assert query(conn) == %{}
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.insider_transactions(client)
  end

  test "insider_holdings/2 fetches by insider CIK", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/insider-holdings/get"
      assert conn.query_string == "insider_cik=0001214128"

      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.insider_holdings(client, insider_cik: "0001214128")
  end

  test "insider_holdings/2 fetches by ticker", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/insider-holdings/get"
      assert conn.query_string == "ticker=AAPL"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.insider_holdings(client, ticker: "AAPL")
  end

  test "insider_holdings/2 forwards both selectors when given", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/insider-holdings/get"
      assert query(conn) == %{"insider_cik" => "0001214128", "ticker" => "AAPL"}
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} =
             Institutional.insider_holdings(client, insider_cik: "0001214128", ticker: "AAPL")
  end

  test "insider_holdings/2 raises when neither selector is given", %{client: client} do
    error = assert_raise ArgumentError, fn -> Institutional.insider_holdings(client) end
    assert error.message =~ "insider_cik"
    assert error.message =~ "ticker"

    assert_raise ArgumentError, ~r/insider_cik/, fn ->
      Institutional.insider_holdings(client, ticker: "")
    end
  end

  test "economic_calendar/2 forwards the date window and both filters", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/economic-calendars/list"

      assert query(conn) == %{
               "start_date" => "20250101",
               "end_date" => "20250331",
               "countries" => "US,GB",
               "impact_levels" => "HIGH,MEDIUM"
             }

      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} =
             Institutional.economic_calendar(client,
               start_date: "20250101",
               end_date: "20250331",
               countries: ["US", "GB"],
               impact_levels: ["HIGH", "MEDIUM"]
             )
  end

  test "economic_calendar/2 passes single values through unchanged", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/economic-calendars/list"

      assert query(conn) == %{
               "start_date" => "20250101",
               "impact_levels" => "LOW"
             }

      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} =
             Institutional.economic_calendar(client, start_date: "20250101", impact_levels: "LOW")
  end

  test "economic_calendar/2 sends no params when none are set", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/fundamentals/economic-calendars/list"
      assert query(conn) == %{}
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, _} = Institutional.economic_calendar(client)
  end

  test "the new endpoints surface api errors as tagged tuples", %{stub: stub} do
    Req.Test.stub(stub, fn conn ->
      conn
      |> Plug.Conn.put_resp_header("content-type", "application/json")
      |> Plug.Conn.send_resp(429, Jason.encode!(%{"code" => "42901", "msg" => "Too many"}))
    end)

    # Zero retry delay: 429 is transient, default backoff would stall.
    client = test_client(stub, retry_delay: fn _ -> 0 end)

    assert {:error, {:rate_limited, %{"code" => "42901"}}} =
             Institutional.institution_holdings(client, institution: "0000320193")
  end
end
