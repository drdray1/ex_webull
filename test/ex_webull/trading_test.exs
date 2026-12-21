defmodule ExWebull.TradingTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures

  setup do
    stub = :"trading_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp version(conn), do: Plug.Conn.get_req_header(conn, "x-version")

  defp transfer_record do
    %{
      "account_id" => "ACC-1",
      "transfer_method" => "ACATS",
      "transfer_id" => "913244769",
      "direction" => "OUTGOING",
      "status" => "COMPLETED",
      "acats_associated_number" => "20262040000840",
      "acats_transfer_types" => "FULL",
      "create_time" => "2026-05-22T02:56:08.353Z",
      "update_time" => "2026-05-22T03:01:51.865Z",
      "transfer_settlement_date" => "2026-05-21"
    }
  end

  test "place_order/4 wraps a single order and omits an unset combo id", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/trading/orders/place"
      assert version(conn) == ["v3"]
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["account_id"] == "ACC-1"
      assert [%{"symbol" => "AAPL"}] = payload["new_orders"]
      refute Map.has_key?(payload, "client_combo_order_id")
      refute Map.has_key?(hd(payload["new_orders"]), "support_trading_session")
      Req.Test.json(conn, %{"client_order_id" => "COID-1"})
    end)

    assert {:ok, %{"client_order_id" => "COID-1"}} =
             ExWebull.Trading.place_order(client, "ACC-1", %{symbol: "AAPL", quantity: "1"})
  end

  test "place_order/4 puts support_trading_session on every order", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/place"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert [
               %{"symbol" => "AAPL", "support_trading_session" => "ALL_DAY"},
               %{"symbol" => "TSLA", "support_trading_session" => "ALL_DAY"}
             ] = payload["new_orders"]

      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.place_order(
      client,
      "ACC-1",
      [%{symbol: "AAPL", quantity: "1"}, %{symbol: "TSLA", quantity: "1"}],
      support_trading_session: "ALL_DAY"
    )
  end

  test "place_order/4 keeps a session an order already carries", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert [
               %{"symbol" => "AAPL", "support_trading_session" => "CORE"},
               %{"symbol" => "TSLA", "support_trading_session" => "NIGHT"}
             ] = payload["new_orders"]

      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.place_order(
      client,
      "ACC-1",
      [
        %{symbol: "AAPL", support_trading_session: "CORE"},
        %{"symbol" => "TSLA", "support_trading_session" => "NIGHT"}
      ],
      support_trading_session: "ALL_DAY"
    )
  end

  test "place_order/4 forwards a combo id and a list of orders", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert payload["client_combo_order_id"] == "CMB-1"
      assert [%{"symbol" => "AAPL"}, %{"symbol" => "TSLA"}] = payload["new_orders"]
      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.place_order(
      client,
      "ACC-1",
      [%{symbol: "AAPL"}, %{symbol: "TSLA"}],
      client_combo_order_id: "CMB-1"
    )
  end

  test "place_order/4 sends option legs through", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert %{"new_orders" => [order]} = Jason.decode!(body)
      assert order["instrument_type"] == "OPTION"
      assert order["option_strategy"] == "SINGLE"
      assert [%{"option_type" => "CALL", "strike_price" => "220.00"}] = order["legs"]
      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.place_order(client, "ACC-1", %{
      instrument_type: "OPTION",
      option_strategy: "SINGLE",
      symbol: "AAPL",
      legs: [%{option_type: "CALL", strike_price: "220.00", option_expire_date: "2026-06-19"}]
    })
  end

  test "preview_order/4 targets the preview path", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/preview"
      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.preview_order(client, "ACC-1", %{symbol: "AAPL"})
  end

  test "preview_order/4 puts support_trading_session on every order", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/preview"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert [%{"symbol" => "AAPL", "support_trading_session" => "ALL"}] = payload["new_orders"]

      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.preview_order(
      client,
      "ACC-1",
      [%{symbol: "AAPL", quantity: "1"}],
      support_trading_session: "ALL"
    )
  end

  test "batch_place_orders/3 posts batch_orders", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/batch-place"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert [%{"symbol" => "AAPL"}, %{"symbol" => "TSLA"}] = Jason.decode!(body)["batch_orders"]
      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.batch_place_orders(client, "ACC-1", [%{symbol: "AAPL"}, %{symbol: "TSLA"}])
  end

  test "batch_place_orders/4 puts support_trading_session on every order", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/batch-place"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)

      assert [
               %{"symbol" => "AAPL", "support_trading_session" => "ALL_DAY"},
               %{"symbol" => "TSLA", "support_trading_session" => "ALL_DAY"}
             ] = payload["batch_orders"]

      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.batch_place_orders(
      client,
      "ACC-1",
      [%{symbol: "AAPL"}, %{symbol: "TSLA"}],
      support_trading_session: "ALL_DAY"
    )
  end

  test "replace_order/3 posts modify_orders", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/replace"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert %{"modify_orders" => [%{"client_order_id" => "X"}]} = Jason.decode!(body)
      Req.Test.json(conn, %{})
    end)

    ExWebull.Trading.replace_order(client, "ACC-1", %{client_order_id: "X"})
  end

  test "cancel_order/3 posts account and client order ids", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/cancel"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert %{"account_id" => "ACC-1", "client_order_id" => "COID-1"} = Jason.decode!(body)
      Req.Test.json(conn, %{"ok" => true})
    end)

    assert {:ok, _} = ExWebull.Trading.cancel_order(client, "ACC-1", "COID-1")
  end

  test "order_history/3 forwards paging options and returns option legs", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/trading/orders/historical-orders/list"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "page_size=100"
      assert q =~ "start_date=2026-01-01"
      assert q =~ "end_date=2026-01-31"
      assert q =~ "last_client_order_id=COID-9"
      Req.Test.json(conn, [option_combo_order()])
    end)

    assert {:ok, [combo]} =
             ExWebull.Trading.order_history(client, "ACC-1",
               page_size: 100,
               start_date: "2026-01-01",
               end_date: "2026-01-31",
               last_client_order_id: "COID-9"
             )

    assert [%{"instrument_type" => "OPTION", "legs" => [leg]}] = combo["orders"]
    assert leg["option_type"] == "CALL"
    assert leg["strike_price"] == "180.00"
    assert leg["option_expire_date"] == "2026-06-19"
  end

  test "order_history/3 sends only account_id when no options given", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.query_string == "account_id=ACC-1"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Trading.order_history(client, "ACC-1")
  end

  test "open_orders/3 hits the open path", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/open-orders/list"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "page_size=50"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Trading.open_orders(client, "ACC-1", page_size: 50)
  end

  test "order_detail/3 sends account_id and client_order_id", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/get"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "client_order_id=COID-1"
      Req.Test.json(conn, option_combo_order())
    end)

    assert {:ok, %{"combo_order_id" => "CMB-1"}} =
             ExWebull.Trading.order_detail(client, "ACC-1", "COID-1")
  end

  test "activities/3 hits the trading activity list", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/activities/cash-activities/list"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "activity_types=TRADE"
      assert q =~ "page_size=200"
      assert q =~ "last_activity_id=ACT-9"
      Req.Test.json(conn, [%{"id" => "ACT-1", "activity_type" => "TRADE"}])
    end)

    assert {:ok, [%{"activity_type" => "TRADE"}]} =
             ExWebull.Trading.activities(client, "ACC-1",
               activity_types: "TRADE",
               start_time: "2026-01-01T00:00:00.000Z",
               page_size: 200,
               last_activity_id: "ACT-9"
             )
  end

  test "open_orders/3 and activities/3 work without options", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/orders/open-orders/list"
      assert conn.query_string == "account_id=ACC-1"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Trading.open_orders(client, "ACC-1")

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/activities/cash-activities/list"
      assert conn.query_string == "account_id=ACC-1"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = ExWebull.Trading.activities(client, "ACC-1")
  end

  test "transfer_activities/2 lists transfers with every optional filter set", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/trading/activities/transfer-activities/list"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "transfer_method=ACATS%2CCRYPTO_TRANSFER"
      assert q =~ "direction=INCOMING"
      assert q =~ "status=PENDING%2CCOMPLETED"
      assert q =~ "acats_transfer_types=FULL"
      assert q =~ "start_time=" <> URI.encode_www_form("2026-08-01T00:00:00.000Z")
      assert q =~ "end_time=" <> URI.encode_www_form("2026-08-03T00:00:00.000Z")
      assert q =~ "pagination_key=KEY-1"
      Req.Test.json(conn, %{"data" => [transfer_record()], "pagination_key" => "KEY-2"})
    end)

    assert {:ok, %{"data" => [%{"transfer_id" => "913244769"}], "pagination_key" => "KEY-2"}} =
             ExWebull.Trading.transfer_activities(client,
               account_id: "ACC-1",
               transfer_method: ["ACATS", "CRYPTO_TRANSFER"],
               direction: "INCOMING",
               status: ["PENDING", "COMPLETED"],
               acats_transfer_types: "FULL",
               start_time: "2026-08-01T00:00:00.000Z",
               end_time: "2026-08-03T00:00:00.000Z",
               pagination_key: "KEY-1"
             )
  end

  test "transfer_activities/2 forwards the pagination key and returns the raw page", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/activities/transfer-activities/list"
      assert conn.query_string =~ "pagination_key=eyJ2IjoxLCJsYXN0SWQiOiI5MTM"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Trading.transfer_activities(client,
               account_id: "ACC-1",
               pagination_key: "eyJ2IjoxLCJsYXN0SWQiOiI5MTM"
             )
  end

  test "transfer_activities/2 sends only account_id when no options given", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/activities/transfer-activities/list"
      assert conn.query_string == "account_id=ACC-1"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Trading.transfer_activities(client, account_id: "ACC-1")
  end

  test "transfer_activities/2 accepts the account id positionally", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "direction=OUTGOING"
      Req.Test.json(conn, %{"data" => []})
    end)

    assert {:ok, %{"data" => []}} =
             ExWebull.Trading.transfer_activities(client, "ACC-1", direction: "OUTGOING")
  end

  test "transfer_activity_detail/2 fetches one transfer record", %{
    stub: stub,
    client: client
  } do
    detail =
      transfer_record()
      |> Map.put("acats_control_number", "20262040000841")
      |> Map.put("contra_broker", %{
        "broker_name" => "Electronic Transaction Clearing, Inc.",
        "dtc_number" => "1619",
        "account_type" => "SINGLE",
        "account_number" => "CVV22689"
      })
      |> Map.put("cash", [])
      |> Map.put("positions", [
        %{
          "asset_type" => "EQUITY",
          "symbol" => "AAPL",
          "quantity" => "10",
          "total_quantity" => "10"
        }
      ])

    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/trading/activities/transfer-activities/get"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "transfer_id=913244769"
      Req.Test.json(conn, detail)
    end)

    assert {:ok, %{"transfer_id" => "913244769", "status" => "COMPLETED"}} =
             ExWebull.Trading.transfer_activity_detail(client,
               account_id: "ACC-1",
               transfer_id: "913244769"
             )
  end

  test "transfer detail accepts positional ids and the transfer_activity alias", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/trading/activities/transfer-activities/get"
      q = conn.query_string
      assert q =~ "account_id=ACC-1"
      assert q =~ "transfer_id=913244769"
      Req.Test.json(conn, transfer_record())
    end)

    assert {:ok, _} = ExWebull.Trading.transfer_activity_detail(client, "ACC-1", "913244769")

    Req.Test.expect(stub, fn conn ->
      assert conn.query_string =~ "transfer_id=913244769"
      Req.Test.json(conn, transfer_record())
    end)

    assert {:ok, _} =
             ExWebull.Trading.transfer_activity(client,
               account_id: "ACC-1",
               transfer_id: "913244769"
             )
  end

  test "transfer endpoints raise ArgumentError when a required id is missing", %{
    client: client
  } do
    assert_raise ArgumentError, ~r/account_id/, fn ->
      ExWebull.Trading.transfer_activities(client)
    end

    assert_raise ArgumentError, ~r/account_id/, fn ->
      ExWebull.Trading.transfer_activities(client, direction: "INCOMING")
    end

    assert_raise ArgumentError, ~r/account_id/, fn ->
      ExWebull.Trading.transfer_activities(client, 12_345)
    end

    assert_raise ArgumentError, ~r/transfer_id/, fn ->
      ExWebull.Trading.transfer_activity_detail(client, account_id: "ACC-1")
    end

    assert_raise ArgumentError, ~r/account_id/, fn ->
      ExWebull.Trading.transfer_activity_detail(client, transfer_id: "913244769")
    end

    assert_raise ArgumentError, ~r/account_id/, fn ->
      ExWebull.Trading.transfer_activity_detail(client)
    end
  end
end
