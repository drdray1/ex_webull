defmodule ExWebull.InstrumentsTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures

  setup do
    stub = :"instruments_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub, retry: false)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  test "stocks/2 defaults category and joins a symbol list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/stocks/profiles/list"
      q = query(conn)
      assert q["category"] == "US_STOCK"
      assert q["symbols"] == "AAPL,TSLA"
      assert q["status"] == "OC"
      refute Map.has_key?(q, "page_size")
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} =
             ExWebull.Instruments.stocks(client, symbols: ["AAPL", "TSLA"], status: "OC")
  end

  test "options/2 forwards contract filters", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/options/contracts/list"
      q = query(conn)
      assert q["category"] == "US_OPTION"
      assert q["underlying_symbols"] == "AAPL"
      assert q["option_type"] == "CALL"
      assert q["end_date"] == "2026-06-19"
      assert q["strike_price_gte"] == "150"
      assert q["page_size"] == "1000"

      Req.Test.json(conn, option_contracts_response())
    end)

    assert {:ok, [call_contract, put_contract]} =
             ExWebull.Instruments.options(client,
               underlying_symbols: "AAPL",
               option_type: "CALL",
               end_date: "2026-06-19",
               strike_price_gte: "150",
               page_size: 1000
             )

    assert call_contract["symbol"] == "AAPL260619C00180000"
    assert call_contract["option_type"] == "CALL"
    assert put_contract["symbol"] == "AAPL260619P00170000"
    assert put_contract["option_type"] == "PUT"
  end

  test "options/2 forwards remaining contract filters verbatim", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/options/contracts/list"
      q = query(conn)
      assert q["category"] == "US_OPTION"
      assert q["status"] == "DELISTING"
      assert q["start_date"] == "2026-03-20"
      assert q["root_symbol"] == "SPXW"
      assert q["style"] == "AMERICAN"
      assert q["strike_price_lte"] == "450"
      assert q["ppind"] == "true"
      assert q["show_deliverables"] == "TRUE"
      assert q["last_instrument_id"] == "INST-9"

      Req.Test.json(conn, option_contracts_response())
    end)

    assert {:ok, _contracts} =
             ExWebull.Instruments.options(client,
               status: "DELISTING",
               start_date: "2026-03-20",
               root_symbol: "SPXW",
               style: "AMERICAN",
               strike_price_lte: "450",
               ppind: true,
               show_deliverables: "TRUE",
               last_instrument_id: "INST-9"
             )
  end

  test "options/2 drops an empty underlying_symbols list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/options/contracts/list"
      q = query(conn)
      assert q["category"] == "US_OPTION"
      refute Map.has_key?(q, "underlying_symbols")
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.options(client, underlying_symbols: [])
  end

  test "options/2 joins a non-empty underlying_symbols list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["underlying_symbols"] == "AAPL,MSFT"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.options(client, underlying_symbols: ["AAPL", "MSFT"])
  end

  test "stocks/2 drops an empty symbols list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/stocks/profiles/list"
      q = query(conn)
      assert q["category"] == "US_STOCK"
      refute Map.has_key?(q, "symbols")
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.stocks(client, symbols: [], status: "OC")
  end

  test "stocks/2 joins a single-element symbol list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["symbols"] == "AAPL"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.stocks(client, symbols: ["AAPL"])
  end

  test "futures/2 drops an empty symbols list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/futures/contracts/list"
      q = query(conn)
      assert q["category"] == "US_FUTURES"
      refute Map.has_key?(q, "symbols")
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.futures(client, symbols: [])
  end

  test "options/2 accepts a single OCC symbol", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["option_symbol"] == "AAPL260619C00180000"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.options(client, option_symbol: "AAPL260619C00180000")
  end

  test "futures lookups default the category", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/futures/contracts/list"
      assert query(conn)["category"] == "US_FUTURES"
      assert query(conn)["symbols"] == "SILZ5,6BM6"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.futures(client, symbols: ["SILZ5", "6BM6"])

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/futures/product-codes/list"
      assert query(conn)["product_class_id"] == "7"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.futures_products(client, product_class_id: 7)

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/futures/product-classes/list"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.futures_product_classes(client)
  end

  test "crypto/2 defaults US_CRYPTO", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/crypto/profiles/list"
      assert query(conn)["category"] == "US_CRYPTO"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.crypto(client)
  end

  test "event contract lookups hit their paths", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/categories/list"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.event_categories(client)

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/series/list"
      assert query(conn)["category"] == "ECONOMICS"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.event_series(client, category: "ECONOMICS")

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/events/list"
      assert query(conn)["series_symbol"] == "JOBS"
      assert query(conn)["status"] == "ACTIVE"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.event_events(client, "JOBS", status: "ACTIVE")

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/markets/list"
      assert query(conn)["series_symbol"] == "JOBS"
      Req.Test.json(conn, [])
    end)

    ExWebull.Instruments.event_markets(client, "JOBS")
  end

  test "company and analyst lookups default US_STOCK", %{stub: stub, client: client} do
    for {fun, path} <- [
          {:company_profile, "/market-data/fundamentals/company-profiles/get"},
          {:analyst_rating, "/market-data/fundamentals/analysis/ratings/get"},
          {:analyst_target_price, "/market-data/fundamentals/analysis/target-prices/get"}
        ] do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path
        q = URI.decode_query(conn.query_string)
        assert q["symbol"] == "AAPL"
        assert q["category"] == "US_STOCK"
        Req.Test.json(conn, %{})
      end)

      apply(ExWebull.Instruments, fun, [client, "AAPL"])
    end
  end

  test "lookups apply their category defaults when opts are omitted", %{
    stub: stub,
    client: client
  } do
    calls = [
      {"/trading/instruments/stocks/profiles/list", "US_STOCK",
       fn -> ExWebull.Instruments.stocks(client) end},
      {"/trading/instruments/options/contracts/list", "US_OPTION",
       fn -> ExWebull.Instruments.options(client) end},
      {"/trading/instruments/futures/contracts/list", "US_FUTURES",
       fn -> ExWebull.Instruments.futures(client) end},
      {"/trading/instruments/futures/product-codes/list", "US_FUTURES",
       fn -> ExWebull.Instruments.futures_products(client) end}
    ]

    for {path, category, call} <- calls do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path
        assert URI.decode_query(conn.query_string)["category"] == category
        Req.Test.json(conn, [])
      end)

      assert {:ok, _} = call.()
    end
  end

  test "event lookups omit absent filters entirely", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/series/list"
      assert conn.query_string == ""
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} = ExWebull.Instruments.event_series(client)

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/event-contracts/events/list"
      assert conn.query_string == "series_symbol=JOBS"
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} = ExWebull.Instruments.event_events(client, "JOBS")
  end

  # ---- event_structured_targets/2 -------------------------------------------

  test "event_structured_targets/2 sends every documented filter", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path ==
               "/market-data/instruments/event-contracts/structured-targets/list"

      q = query(conn)

      assert q["structured_target_ids"] ==
               "446902de-3e39-4562-b546-250a07f6d275,1b7b9d2e-54c3-492f-9d3a-a6d1"

      assert q["type"] == "basketball_team"
      assert q["pagination_key"] == "eyJ2IjoxLCJwYWdlSW5kZXgiOjJ9"

      Req.Test.json(conn, %{
        "data" => [
          %{
            "structured_target_id" => "446902de-3e39-4562-b546-250a07f6d275",
            "name" => "Providence",
            "team_name" => "Friars",
            "type" => "basketball_team",
            "abbreviation" => "PROV"
          }
        ],
        "pagination_key" => "eyJ2IjoxLCJwYWdlSW5kZXgiOjN9"
      })
    end)

    assert {:ok, %{"data" => [target], "pagination_key" => next}} =
             ExWebull.Instruments.event_structured_targets(client,
               structured_target_ids: [
                 "446902de-3e39-4562-b546-250a07f6d275",
                 "1b7b9d2e-54c3-492f-9d3a-a6d1"
               ],
               type: "basketball_team",
               pagination_key: "eyJ2IjoxLCJwYWdlSW5kZXgiOjJ9"
             )

    assert target["abbreviation"] == "PROV"
    assert next == "eyJ2IjoxLCJwYWdlSW5kZXgiOjN9"
  end

  test "event_structured_targets/2 takes the ids positionally, as a string or a list", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path ==
               "/market-data/instruments/event-contracts/structured-targets/list"

      q = query(conn)
      assert q["structured_target_ids"] == "446902de-3e39-4562-b546-250a07f6d275"
      refute Map.has_key?(q, "type")
      refute Map.has_key?(q, "pagination_key")
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Instruments.event_structured_targets(
               client,
               "446902de-3e39-4562-b546-250a07f6d275"
             )

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["structured_target_ids"] ==
               "446902de-3e39-4562-b546-250a07f6d275,1b7b9d2e-54c3-492f-9d3a-a6d1"

      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Instruments.event_structured_targets(client, [
               "446902de-3e39-4562-b546-250a07f6d275",
               "1b7b9d2e-54c3-492f-9d3a-a6d1"
             ])
  end

  test "event_structured_targets/2 narrows by type alone and drops empty ids", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path ==
               "/market-data/instruments/event-contracts/structured-targets/list"

      q = query(conn)
      assert q["type"] == "basketball_team"
      refute Map.has_key?(q, "structured_target_ids")
      refute Map.has_key?(q, "pagination_key")
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Instruments.event_structured_targets(client,
               structured_target_ids: [],
               type: "basketball_team"
             )
  end

  test "event_structured_targets/2 requires a selector", %{client: client} do
    # The reference OpenAPI marks every query parameter optional, but
    # the client requires :structured_target_ids or :type; raises all
    # happen before any request, so no stub is needed.
    assert_raise ArgumentError, ":structured_target_ids or :type is required", fn ->
      ExWebull.Instruments.event_structured_targets(client)
    end

    assert_raise ArgumentError, fn ->
      ExWebull.Instruments.event_structured_targets(client, "")
    end

    assert_raise ArgumentError, fn ->
      ExWebull.Instruments.event_structured_targets(client, pagination_key: "eyJ2IjoxfQ==")
    end
  end

  test "structured_targets/2 is an alias for event_structured_targets/2", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path ==
               "/market-data/instruments/event-contracts/structured-targets/list"

      assert query(conn)["type"] == "basketball_team"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Instruments.structured_targets(client, type: "basketball_team")
  end

  # ---- all_option_contracts/3 ------------------------------------------------

  defp contract_row(overrides) do
    Map.merge(
      %{
        "instrument_id" => "INST-0",
        "symbol" => "AAPL260619C00180000",
        "underlying_symbol" => "AAPL",
        "option_type" => "CALL",
        "expiration_date" => "2026-06-19",
        "strike_price" => "180.00",
        "multiplier" => "100",
        "exercise_style" => "AMERICAN",
        "status" => "LISTING"
      },
      overrides
    )
  end

  defp fresh_client(prefix) do
    stub = :"#{prefix}_stub_#{System.unique_integer([:positive])}"
    {stub, test_client(stub, retry: false)}
  end

  test "all_option_contracts/3 pages until an empty page and concatenates typed rows" do
    {stub, client} = fresh_client(:all_option_contracts)

    first = contract_row(%{"instrument_id" => "INST-1"})

    second =
      contract_row(%{
        "instrument_id" => "INST-2",
        "symbol" => "AAPL261231P00000500",
        "option_type" => "P",
        "expiration_date" => "2026-12-31",
        "strike_price" => "0.50"
      })

    third = contract_row(%{"instrument_id" => "INST-3"})

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/instruments/options/contracts/list"
      q = query(conn)
      assert q["category"] == "US_OPTION"
      assert q["underlying_symbols"] == "AAPL"
      assert q["page_size"] == "1000"
      refute Map.has_key?(q, "last_instrument_id")
      Req.Test.json(conn, [first, second])
    end)

    Req.Test.expect(stub, fn conn ->
      q = query(conn)
      assert q["underlying_symbols"] == "AAPL"
      assert q["last_instrument_id"] == "INST-2"
      Req.Test.json(conn, [third])
    end)

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["last_instrument_id"] == "INST-3"
      Req.Test.json(conn, [])
    end)

    assert {:ok, contracts} = ExWebull.Instruments.all_option_contracts(client, "AAPL")

    assert [call, put, last] = contracts

    assert call == %{
             symbol: "AAPL260619C00180000",
             option_type: "CALL",
             expiry: ~D[2026-06-19],
             strike: Decimal.new("180.00"),
             multiplier: "100",
             style: "AMERICAN",
             status: "LISTING"
           }

    assert put.option_type == "PUT"
    assert put.expiry == ~D[2026-12-31]
    assert put.strike == Decimal.new("0.50")
    assert last.symbol == "AAPL260619C00180000"
    assert last.strike == Decimal.new("180.00")

    assert ExWebull.Instruments.option_expiries(contracts) == [
             ~D[2026-06-19],
             ~D[2026-12-31]
           ]
  end

  test "all_option_contracts/3 stops when the cursor stops advancing" do
    {stub, client} = fresh_client(:all_option_contracts_stalled_cursor)
    row = contract_row(%{})

    Req.Test.expect(stub, fn conn ->
      refute Map.has_key?(query(conn), "last_instrument_id")
      Req.Test.json(conn, [row])
    end)

    # The API repeats the same row instead of advancing: the loop must
    # terminate instead of spinning forever.
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["last_instrument_id"] == "INST-0"
      Req.Test.json(conn, [row])
    end)

    assert {:ok, [_first, _repeat]} = ExWebull.Instruments.all_option_contracts(client, "AAPL")
  end

  test "all_option_contracts/3 accepts the underlying as a list or a string" do
    {stub, client} = fresh_client(:all_option_contracts_underlying)

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["underlying_symbols"] == "AAPL,MSFT"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.all_option_contracts(client, ["AAPL", "MSFT"])

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["underlying_symbols"] == "SPY"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.all_option_contracts(client, "SPY")
  end

  test "all_option_contracts/3 clamps page_size to the API max of 1000" do
    {stub, client} = fresh_client(:all_option_contracts_page_size)

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["page_size"] == "1000"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.all_option_contracts(client, "AAPL", page_size: 5000)

    Req.Test.expect(stub, fn conn ->
      assert query(conn)["page_size"] == "250"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Instruments.all_option_contracts(client, "AAPL", page_size: 250)
  end

  test "all_option_contracts/3 forwards every options/2 filter" do
    {stub, client} = fresh_client(:all_option_contracts_filters)

    Req.Test.expect(stub, fn conn ->
      q = query(conn)
      assert q["category"] == "US_OPTION"
      assert q["underlying_symbols"] == "AAPL"
      assert q["option_symbol"] == "AAPL260619C00180000"
      assert q["status"] == "DELISTING"
      assert q["start_date"] == "2026-06-19"
      assert q["end_date"] == "2026-12-18"
      assert q["root_symbol"] == "SPY"
      assert q["option_type"] == "PUT"
      assert q["style"] == "EUROPEAN"
      assert q["strike_price_gte"] == "1"
      assert q["strike_price_lte"] == "10"
      assert q["ppind"] == "TRUE"
      assert q["show_deliverables"] == "TRUE"
      assert q["page_size"] == "500"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} =
             ExWebull.Instruments.all_option_contracts(client, "AAPL",
               option_symbol: "AAPL260619C00180000",
               status: "DELISTING",
               start_date: "2026-06-19",
               end_date: "2026-12-18",
               root_symbol: "SPY",
               option_type: "PUT",
               style: "EUROPEAN",
               strike_price_gte: "1",
               strike_price_lte: "10",
               ppind: "TRUE",
               show_deliverables: "TRUE",
               page_size: 500
             )
  end

  test "all_option_contracts/3 fails on undecodable rows, naming the row" do
    {stub, client} = fresh_client(:all_option_contracts_bad_rows)

    base = %{
      "instrument_id" => "INST-1",
      "symbol" => "AAPL260619C00180000",
      "option_type" => "CALL",
      "expiration_date" => "2026-06-19",
      "strike_price" => "180.00"
    }

    bad_rows = [
      {Map.put(base, "symbol", ""), {:invalid_symbol, ""}},
      {Map.put(base, "option_type", "XX"), {:invalid_option_type, "XX"}},
      {Map.put(base, "expiration_date", "19-06-2026"), {:invalid_expiry, "19-06-2026"}},
      {Map.put(base, "expiration_date", 20_260_619), {:invalid_expiry, 20_260_619}},
      {Map.delete(base, "expiration_date"), :missing_expiry},
      {Map.put(base, "strike_price", "mostly"), {:invalid_strike, "mostly"}},
      {Map.put(base, "strike_price", %{}), {:invalid_strike, %{}}},
      {Map.delete(base, "strike_price"), :missing_strike},
      {"not-a-map", {:expected_map, "not-a-map"}}
    ]

    for {row, reason} <- bad_rows do
      Req.Test.expect(stub, fn conn -> Req.Test.json(conn, [row]) end)

      assert {:error, {:invalid_contract, ^reason, ^row}} =
               ExWebull.Instruments.all_option_contracts(client, "AAPL")
    end
  end

  test "all_option_contracts/3 propagates API errors and rejects non-list bodies" do
    {stub, _client} = fresh_client(:all_option_contracts_errors)

    # Req retries 5xx, so this must be a persistent stub rather than a
    # single queued expectation. A zero retry delay keeps the exhausted
    # retries from costing real time.
    Req.Test.stub(stub, fn conn -> Plug.Conn.send_resp(conn, 500, "boom") end)
    client = test_client(stub, retry_delay: fn _ -> 0 end)

    assert {:error, {:api_error, 500, _}} =
             ExWebull.Instruments.all_option_contracts(client, "AAPL")

    Req.Test.stub(stub, fn conn -> Req.Test.json(conn, %{"unexpected" => true}) end)

    assert {:error, {:invalid_body, %{"unexpected" => true}}} =
             ExWebull.Instruments.all_option_contracts(client, "AAPL")
  end

  test "option_expiries/1 returns sorted unique dates" do
    chain = [
      %{symbol: "A", option_type: "CALL", expiry: ~D[2026-06-19], strike: Decimal.new("1")},
      %{symbol: "B", option_type: "PUT", expiry: ~D[2026-03-20], strike: Decimal.new("2")},
      %{symbol: "C", option_type: "CALL", expiry: ~D[2026-06-19], strike: Decimal.new("3")}
    ]

    assert ExWebull.Instruments.option_expiries(chain) == [~D[2026-03-20], ~D[2026-06-19]]
    assert ExWebull.Instruments.expiries(chain) == ExWebull.Instruments.option_expiries(chain)
  end
end
