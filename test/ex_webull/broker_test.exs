defmodule ExWebull.BrokerTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures

  alias ExWebull.Broker
  alias ExWebull.Client

  setup do
    stub = :"broker_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  describe "client wiring" do
    test "broker_base_url/0 defaults to the production host" do
      assert Client.broker_base_url() == "https://broker-api.webull.com"
    end

    test "new_broker/3 points at the broker host" do
      req = Client.new_broker("ak", "sk")
      assert req.options.base_url == Client.broker_base_url()
      assert req.options.base_url != Client.base_url()
    end

    test "an explicit base_url on new_broker/3 still wins" do
      req = Client.new_broker("ak", "sk", base_url: "https://example.test")
      assert req.options.base_url == "https://example.test"
    end

    test "ExWebull.new_broker/3 delegates to the client" do
      assert ExWebull.new_broker("ak", "sk").options.base_url == Client.broker_base_url()
    end

    # Single test on purpose, mirroring client_test.exs: the config
    # override and the default assertion would race each other if split
    # across tests sharing this global env key. No other module reads
    # :broker_base_url, and tests within one module run sequentially.
    test "config :ex_webull, :config, :broker_base_url overrides the default" do
      previous = Application.get_env(:ex_webull, :config, [])

      try do
        Application.put_env(
          :ex_webull,
          :config,
          Keyword.put(previous, :broker_base_url, "https://broker-api.sandbox.webull.com")
        )

        assert Client.broker_base_url() == "https://broker-api.sandbox.webull.com"

        assert Client.new_broker("ak", "sk").options.base_url ==
                 "https://broker-api.sandbox.webull.com"
      after
        Application.put_env(:ex_webull, :config, previous)
      end
    end
  end

  describe "master data" do
    test "enums/2 fetches the enum dictionary", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/broker/master-data/enums/list"
        assert conn.query_string == "data_type=ORDER_STATUS"
        Req.Test.json(conn, %{"enums" => [%{"code" => "FILLED", "name" => "FILLED"}]})
      end)

      assert {:ok, %{"enums" => [%{"code" => "FILLED"}]}} =
               Broker.enums(client, data_type: "ORDER_STATUS")
    end

    test "enums/2 forwards :parent_code", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/master-data/enums/list"
        q = query(conn)
        assert q["data_type"] == "CORPORATE_ACTION_TYPE"
        assert q["parent_code"] == "PARENT-1"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.enums(client, data_type: "CORPORATE_ACTION_TYPE", parent_code: "PARENT-1")
    end

    test "enums/2 raises without :data_type", %{client: client} do
      assert_raise ArgumentError, ~r/:data_type/, fn -> Broker.enums(client) end
    end

    test "trading_calendars/2 fetches the calendar", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/master-data/trading-calendars/list"
        q = query(conn)
        assert q["market"] == "US"
        assert q["instrument_type"] == "STOCK"
        assert q["year"] == "2026"
        Req.Test.json(conn, %{"days" => [%{"date" => "2026-01-02", "open" => "09:30"}]})
      end)

      assert {:ok, %{"days" => _}} =
               Broker.trading_calendars(client,
                 market: "US",
                 instrument_type: "STOCK",
                 year: 2026
               )
    end

    test "trading_calendars/2 forwards exchange and month bounds", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/master-data/trading-calendars/list"
        q = query(conn)
        assert q["market"] == "US"
        assert q["instrument_type"] == "ETF"
        assert q["year"] == "2025"
        assert q["exchange"] == "NYSE"
        assert q["start_month"] == "1"
        assert q["end_month"] == "6"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.trading_calendars(client,
                 market: "US",
                 instrument_type: "ETF",
                 year: 2025,
                 exchange: "NYSE",
                 start_month: 1,
                 end_month: 6
               )
    end

    test "trading_calendars/2 raises on each missing required option", %{client: client} do
      assert_raise ArgumentError, ~r/:market/, fn ->
        Broker.trading_calendars(client, instrument_type: "STOCK", year: 2026)
      end

      assert_raise ArgumentError, ~r/:instrument_type/, fn ->
        Broker.trading_calendars(client, market: "US", year: 2026)
      end

      assert_raise ArgumentError, ~r/:year/, fn ->
        Broker.trading_calendars(client, market: "US", instrument_type: "STOCK")
      end
    end
  end

  describe "instruments" do
    test "stock_profiles/2 fetches profiles", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/instruments/stocks/profiles/list"
        assert conn.query_string == "symbols=AAPL"
        Req.Test.json(conn, %{"stocks" => [%{"symbol" => "AAPL", "status" => "VALID"}]})
      end)

      assert {:ok, %{"stocks" => [%{"symbol" => "AAPL"}]}} =
               Broker.stock_profiles(client, symbols: "AAPL")
    end

    test "stock_profiles/2 joins a symbol list and forwards filters", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/instruments/stocks/profiles/list"
        q = query(conn)
        assert q["symbols"] == "AAPL,MSFT"
        assert q["category"] == "US_STOCK"
        assert q["sub_category"] == "CORP"
        assert q["status"] == "VALID"
        assert q["pagination_key"] == "PAGE-1"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.stock_profiles(client,
                 symbols: ["AAPL", "MSFT"],
                 category: "US_STOCK",
                 sub_category: "CORP",
                 status: "VALID",
                 pagination_key: "PAGE-1"
               )
    end

    test "stock_profiles/2 raises on missing or empty :symbols", %{client: client} do
      assert_raise ArgumentError, ~r/:symbols/, fn -> Broker.stock_profiles(client) end

      assert_raise ArgumentError, ~r/:symbols/, fn ->
        Broker.stock_profiles(client, symbols: [])
      end
    end

    test "corporate_action/2 fetches one event", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/instruments/stocks/corporate-actions/get"
        assert conn.query_string == "event_id=EVT-1"
        Req.Test.json(conn, %{"event_id" => "EVT-1", "action_type" => "DIVIDEND"})
      end)

      assert {:ok, %{"event_id" => "EVT-1"}} = Broker.corporate_action(client, event_id: "EVT-1")
    end

    test "corporate_action/2 raises without :event_id", %{client: client} do
      assert_raise ArgumentError, ~r/:event_id/, fn -> Broker.corporate_action(client) end
    end
  end

  describe "assets and activities" do
    test "asset_summary/2 fetches the broker summary", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/assets/summaries/get"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, %{"account_id" => "ACC-1", "total_assets" => "10000.00"})
      end)

      assert {:ok, %{"total_assets" => "10000.00"}} =
               Broker.asset_summary(client, account_id: "ACC-1")
    end

    test "asset_summary/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.asset_summary(client) end
    end

    test "balances/2 hits the broker balances path", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/broker/assets/balances/get"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, balance_response())
      end)

      assert {:ok, %{"account_id" => "ACC-1"}} = Broker.balances(client, account_id: "ACC-1")
    end

    test "balances/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.balances(client) end
    end

    test "positions/2 lists broker positions", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/assets/positions/list"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, [%{"symbol" => "AAPL", "quantity" => "10"}])
      end)

      assert {:ok, [%{"symbol" => "AAPL"}]} = Broker.positions(client, account_id: "ACC-1")
    end

    test "positions/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.positions(client) end
    end

    test "cash_activities/2 lists activities", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/activities/cash-activities/list"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, [%{"activity_type" => "TRADE", "amount" => "-100.00"}])
      end)

      assert {:ok, [%{"activity_type" => "TRADE"}]} =
               Broker.cash_activities(client, account_id: "ACC-1")
    end

    test "cash_activities/2 forwards filters and pagination", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/activities/cash-activities/list"
        q = query(conn)
        assert q["account_id"] == "ACC-1"
        assert q["activity_types"] == "TRADE,FEES"
        assert q["start_time"] == "2026-01-01T00:00:00.000Z"
        assert q["end_time"] == "2026-01-31T23:59:59.000Z"
        assert q["pagination_key"] == "PAGE-2"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.cash_activities(client,
                 account_id: "ACC-1",
                 activity_types: "TRADE,FEES",
                 start_time: "2026-01-01T00:00:00.000Z",
                 end_time: "2026-01-31T23:59:59.000Z",
                 pagination_key: "PAGE-2"
               )
    end

    test "cash_activities/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.cash_activities(client) end
    end
  end

  describe "order queries" do
    test "open_orders/2 lists working orders", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/broker/orders/open-orders/list"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, [%{"client_order_id" => "COID-1", "status" => "NEW"}])
      end)

      assert {:ok, [%{"client_order_id" => "COID-1"}]} =
               Broker.open_orders(client, account_id: "ACC-1")
    end

    test "open_orders/2 forwards pagination", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/open-orders/list"
        q = query(conn)
        assert q["account_id"] == "ACC-1"
        assert q["page_size"] == "50"
        assert q["pagination_key"] == "PAGE-9"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.open_orders(client,
                 account_id: "ACC-1",
                 page_size: 50,
                 pagination_key: "PAGE-9"
               )
    end

    test "open_orders/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.open_orders(client) end
    end

    test "order_detail/2 by client_order_id", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/get"
        assert conn.query_string == "account_id=ACC-1&client_order_id=COID-1"
        Req.Test.json(conn, %{"client_order_id" => "COID-1", "status" => "FILLED"})
      end)

      assert {:ok, %{"status" => "FILLED"}} =
               Broker.order_detail(client, account_id: "ACC-1", client_order_id: "COID-1")
    end

    test "order_detail/2 by order_id", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/get"
        assert conn.query_string == "account_id=ACC-1&order_id=ORD-1"
        Req.Test.json(conn, %{"order_id" => "ORD-1", "status" => "CANCELED"})
      end)

      assert {:ok, %{"order_id" => "ORD-1"}} =
               Broker.order_detail(client, account_id: "ACC-1", order_id: "ORD-1")
    end

    test "order_detail/2 forwards both ids when given", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/get"
        q = query(conn)
        assert q["client_order_id"] == "COID-1"
        assert q["order_id"] == "ORD-1"
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} =
               Broker.order_detail(client,
                 account_id: "ACC-1",
                 client_order_id: "COID-1",
                 order_id: "ORD-1"
               )
    end

    test "order_detail/2 raises with neither id", %{client: client} do
      assert_raise ArgumentError, ~r/client_order_id.*order_id|order_id.*client_order_id/, fn ->
        Broker.order_detail(client, account_id: "ACC-1")
      end
    end

    test "order_detail/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn ->
        Broker.order_detail(client, client_order_id: "COID-1")
      end
    end

    test "historical_orders/2 lists filled orders", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/historical-orders/list"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, [%{"client_order_id" => "COID-1", "status" => "FILLED"}])
      end)

      assert {:ok, [%{"status" => "FILLED"}]} =
               Broker.historical_orders(client, account_id: "ACC-1")
    end

    test "historical_orders/2 forwards dates and pagination", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/historical-orders/list"
        q = query(conn)
        assert q["account_id"] == "ACC-1"
        assert q["start_date"] == "20260101"
        assert q["end_date"] == "20260131"
        assert q["page_size"] == "100"
        assert q["pagination_key"] == "PAGE-3"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.historical_orders(client,
                 account_id: "ACC-1",
                 start_date: "20260101",
                 end_date: "20260131",
                 page_size: 100,
                 pagination_key: "PAGE-3"
               )
    end

    test "historical_orders/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.historical_orders(client) end
    end

    test "executions/2 lists fills", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/executions/list"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, [%{"exec_id" => "EX-1", "quantity" => "10"}])
      end)

      assert {:ok, [%{"exec_id" => "EX-1"}]} = Broker.executions(client, account_id: "ACC-1")
    end

    test "executions/2 forwards client_order_id, dates, and pagination", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/orders/executions/list"
        q = query(conn)
        assert q["account_id"] == "ACC-1"
        assert q["client_order_id"] == "COID-1"
        assert q["start_date"] == "20260201"
        assert q["end_date"] == "20260228"
        assert q["page_size"] == "20"
        assert q["pagination_key"] == "PAGE-4"
        Req.Test.json(conn, [])
      end)

      assert {:ok, []} =
               Broker.executions(client,
                 account_id: "ACC-1",
                 client_order_id: "COID-1",
                 start_date: "20260201",
                 end_date: "20260228",
                 page_size: 20,
                 pagination_key: "PAGE-4"
               )
    end

    test "executions/2 raises without :account_id", %{client: client} do
      assert_raise ArgumentError, ~r/:account_id/, fn -> Broker.executions(client) end
    end
  end

  describe "one-argument form" do
    test "builds a client from :broker_base_url and hits the broker path", %{stub: stub} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/broker/assets/balances/get"
        assert conn.query_string == "account_id=ACC-1"
        Req.Test.json(conn, balance_response())
      end)

      assert {:ok, %{"account_id" => "ACC-1"}} =
               Broker.balances(account_id: "ACC-1", plug: {Req.Test, stub})
    end

    test "order_detail/1 enforces the either-or rule without a client", %{stub: _stub} do
      assert_raise ArgumentError, fn -> Broker.order_detail(account_id: "ACC-1") end
    end
  end
end
