defmodule ExWebull.MarketData.StockTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.MarketData.Stock

  setup do
    stub = :"md_stock_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  @day 86_400_000

  defp bar(ms, price \\ "1.0"), do: %{"time" => ms, "close" => price}

  test "snapshot/3 joins symbols and defaults category", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/snapshots/list"
      q = query(conn)
      assert q["symbols"] == "AAPL,TSLA"
      assert q["category"] == "US_STOCK"
      assert q["overnight_required"] == "true"
      refute Map.has_key?(q, "extend_hour_required")
      Req.Test.json(conn, [%{"symbol" => "AAPL", "price" => "180.50"}])
    end)

    assert {:ok, [%{"price" => "180.50"}]} =
             Stock.snapshot(client, ["AAPL", "TSLA"], overnight_required: "true")
  end

  test "snapshot/3 honours an explicit category", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["category"] == "US_ETF"
      Req.Test.json(conn, [])
    end)

    Stock.snapshot(client, "SPY", category: "US_ETF")
  end

  test "quotes/3 sends symbol and depth", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/depths/list"
      q = query(conn)
      assert q["symbol"] == "AAPL"
      assert q["depth"] == "L2"
      Req.Test.json(conn, %{})
    end)

    Stock.quotes(client, "AAPL", depth: "L2")
  end

  test "tick/3 sends count and trading sessions", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/ticks/list"
      q = query(conn)
      assert q["count"] == "100"
      assert q["trading_sessions"] == "PRE,RTH"
      Req.Test.json(conn, %{})
    end)

    Stock.tick(client, "AAPL", count: 100, trading_sessions: ["PRE", "RTH"])
  end

  test "tick/3 defaults count and trading sessions so the v3 call is valid", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/ticks/list"
      q = query(conn)
      assert q["category"] == "US_STOCK"
      assert q["count"] == "30"
      assert q["trading_sessions"] == "PRE,RTH,ATH,OVN"
      Req.Test.json(conn, %{})
    end)

    Stock.tick(client, "AAPL")
  end

  test "tick/3 falls back to the default sessions for an empty list", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert query(conn)["trading_sessions"] == "PRE,RTH,ATH,OVN"
      Req.Test.json(conn, %{})
    end)

    Stock.tick(client, "AAPL", trading_sessions: [])
  end

  test "bars/4 posts a JSON body with timespan and time bounds", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/market-data/stocks/bars/list"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["symbols"] == ["AAPL"]
      assert payload["category"] == "US_STOCK"
      assert payload["timespan"] == "D"
      assert payload["count"] == 30
      assert payload["start_time"] == 1_767_225_600_000
      assert payload["adjust_type"] == "PRE_ADJ"
      Req.Test.json(conn, %{"result" => []})
    end)

    Stock.bars(client, "AAPL", "D",
      count: 30,
      start_time: 1_767_225_600_000,
      adjust_type: "PRE_ADJ"
    )
  end

  test "batch_bars/4 posts a symbol array", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/market-data/stocks/bars/list"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["symbols"] == ["AAPL", "TSLA"]
      assert payload["timespan"] == "D"
      assert payload["category"] == "US_STOCK"
      refute Map.has_key?(payload, "count")
      Req.Test.json(conn, %{"result" => []})
    end)

    Stock.batch_bars(client, ["AAPL", "TSLA"], "D")
  end

  test "footprint/4 sends granularity and sessions", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/footprints/list"
      q = query(conn)
      assert q["timespan"] == "M5"
      assert q["trading_sessions"] == "RTH"
      Req.Test.json(conn, %{})
    end)

    Stock.footprint(client, "AAPL", "M5", trading_sessions: "RTH")
  end

  test "noii_snapshot/4 and noii_bars/4 send the imbalance type", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/noii-snapshots/list"
      assert query(conn)["imbalance_action_type"] == "PRE_OPEN"
      Req.Test.json(conn, %{})
    end)

    Stock.noii_snapshot(client, "AAPL", "PRE_OPEN")

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/stocks/noii-bars/list"
      assert query(conn)["imbalance_action_type"] == "PRE_CLOSE"
      Req.Test.json(conn, %{})
    end)

    Stock.noii_bars(client, "AAPL", "PRE_CLOSE")
  end

  test "every function applies its defaults when opts are omitted", %{stub: stub, client: client} do
    calls = [
      {"/market-data/stocks/snapshots/list", fn -> Stock.snapshot(client, "AAPL") end},
      {"/market-data/stocks/depths/list", fn -> Stock.quotes(client, "AAPL") end},
      {"/market-data/stocks/ticks/list", fn -> Stock.tick(client, "AAPL") end},
      {"/market-data/stocks/bars/list", fn -> Stock.bars(client, "AAPL", "D") end},
      {"/market-data/stocks/footprints/list", fn -> Stock.footprint(client, "AAPL", "M1") end}
    ]

    for {path, call} <- calls do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path

        params =
          if conn.method == "POST" do
            {:ok, body, _conn} = Plug.Conn.read_body(conn)
            Jason.decode!(body)
          else
            URI.decode_query(conn.query_string)
          end

        assert params["category"] == "US_STOCK"
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = call.()
    end
  end

  describe "lookback windows" do
    defp assert_clamped_to_floor(sent_ms, timespan) do
      assert_in_delta sent_ms, Stock.window_start(timespan), 5_000
    end

    test "window_start/2 returns the documented floors",
      do:
        assert(
          {
            Stock.window_start("D", 0),
            Stock.window_start("W", 0),
            Stock.window_start("M15", 0),
            Stock.window_start("S5", 0)
          } == {-1_825 * @day, -1_825 * @day, -180 * @day, nil}
        )

    # Regression: holo's daily equity collector failed on NAIL (IPO 2014)
    # with 417 ILLEGAL_PARAMETER 'start_time cannot be earlier than 1825
    # days ago for daily timespan'.
    test "bars/4 clamps a daily start_time older than the 1,825-day window", %{
      stub: stub,
      client: client
    } do
      eight_years_ago = System.system_time(:millisecond) - 8 * 365 * @day

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/stocks/bars/list"
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert payload["timespan"] == "D"
        assert_clamped_to_floor(payload["start_time"], "D")
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} = Stock.bars(client, "NAIL", "D", start_time: eight_years_ago)
    end

    test "bars/4 clamps an out-of-window end_time too", %{stub: stub, client: client} do
      eight_years_ago = System.system_time(:millisecond) - 8 * 365 * @day

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert_in_delta payload["start_time"], Stock.window_start("D"), 5_000
        assert_in_delta payload["end_time"], Stock.window_start("D"), 5_000
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} =
               Stock.bars(client, "NAIL", "D",
                 start_time: eight_years_ago,
                 end_time: eight_years_ago + @day
               )
    end

    test "bars/4 leaves in-window timestamps untouched", %{stub: stub, client: client} do
      now = System.system_time(:millisecond)
      start_time = now - 100 * @day
      end_time = now - 50 * @day

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert payload["timespan"] == "M15"
        assert payload["start_time"] == start_time
        assert payload["end_time"] == end_time
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} =
               Stock.bars(client, "AAPL", "M15", start_time: start_time, end_time: end_time)
    end

    test "bars/4 clamps an intraday start_time to the 180-day window", %{
      stub: stub,
      client: client
    } do
      three_hundred_days_ago = System.system_time(:millisecond) - 300 * @day

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert payload["timespan"] == "M5"
        assert_clamped_to_floor(payload["start_time"], "M5")
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} = Stock.bars(client, "AAPL", "M5", start_time: three_hundred_days_ago)
    end

    test "bars/4 leaves a timespan with no known window untouched", %{stub: stub, client: client} do
      ten_years_ago = System.system_time(:millisecond) - 3650 * @day

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body)["start_time"] == ten_years_ago
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} = Stock.bars(client, "AAPL", "S5", start_time: ten_years_ago)
    end

    test "batch_bars/4 clamps an out-of-window daily range", %{stub: stub, client: client} do
      eight_years_ago = System.system_time(:millisecond) - 8 * 365 * @day

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert payload["timespan"] == "D"
        assert_clamped_to_floor(payload["start_time"], "D")
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, _} = Stock.batch_bars(client, ["NAIL"], "D", start_time: eight_years_ago)
    end
  end

  describe "bars_history/4" do
    test "pages backward and returns every bar newest first", %{stub: stub, client: client} do
      now = System.system_time(:millisecond)

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/stocks/bars/list"
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        assert payload["timespan"] == "D"
        assert payload["count"] == 3
        refute Map.has_key?(payload, "end_time")
        assert_in_delta payload["start_time"], Stock.window_start("D"), 5_000
        Req.Test.json(conn, %{"result" => [bar(now), bar(now - @day), bar(now - 2 * @day)]})
      end)

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)
        # Cursor: one millisecond before the oldest bar of the previous page.
        assert payload["end_time"] == now - 2 * @day - 1
        Req.Test.json(conn, %{"result" => [bar(now - 3 * @day)]})
      end)

      assert {:ok, bars} = Stock.bars_history(client, "AAPL", "D", count: 3)

      assert bars == [bar(now), bar(now - @day), bar(now - 2 * @day), bar(now - 3 * @day)]
    end

    test "stops when the oldest bar has reached the window floor", %{stub: stub, client: client} do
      floor = Stock.window_start("D")

      Req.Test.expect(stub, fn conn ->
        Req.Test.json(conn, %{"result" => [bar(floor + 5 * @day), bar(floor)]})
      end)

      assert {:ok, bars} = Stock.bars_history(client, "AAPL", "D", count: 2)
      assert bars == [bar(floor + 5 * @day), bar(floor)]
    end

    test "stops at max_pages", %{stub: stub, client: client} do
      now = System.system_time(:millisecond)

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        refute Map.has_key?(Jason.decode!(body), "end_time")
        Req.Test.json(conn, %{"result" => [bar(now), bar(now - @day), bar(now - 2 * @day)]})
      end)

      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body)["end_time"] == now - 2 * @day - 1

        Req.Test.json(conn, %{
          "result" => [
            bar(now - 3 * @day, "2.0"),
            bar(now - 4 * @day, "2.0"),
            bar(now - 5 * @day, "2.0")
          ]
        })
      end)

      assert {:ok, bars} = Stock.bars_history(client, "AAPL", "D", count: 3, max_pages: 2)
      assert length(bars) == 6
    end

    test "returns a bare bar list with duplicates removed", %{stub: stub, client: client} do
      now = System.system_time(:millisecond)

      Req.Test.expect(stub, fn conn ->
        Req.Test.json(conn, [bar(now), bar(now)])
      end)

      assert {:ok, [single]} = Stock.bars_history(client, "AAPL", "D", count: 3)
      assert single == bar(now)
    end

    test "returns the first error without paging further", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        conn
        |> Plug.Conn.put_status(417)
        |> Req.Test.json(%{"error_code" => "ILLEGAL_PARAMETER"})
      end)

      assert Stock.bars_history(client, "NAIL", "D", count: 3) ==
               {:error, {:api_error, 417, %{"error_code" => "ILLEGAL_PARAMETER"}}}
    end
  end
end
