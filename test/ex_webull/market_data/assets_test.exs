defmodule ExWebull.MarketData.AssetClassesTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.MarketData.{Crypto, Event, Futures, Option}

  setup do
    stub = :"md_assets_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  describe "options" do
    test "snapshot/3 joins OCC symbols", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/options/snapshots/list"
        q = query(conn)
        assert q["symbols"] == "AAPL260619C00180000,AAPL260619P00170000"
        assert q["category"] == "US_OPTION"
        Req.Test.json(conn, [%{"symbol" => "AAPL260619C00180000", "delta" => "0.51"}])
      end)

      assert {:ok, [%{"delta" => "0.51"}]} =
               Option.snapshot(client, ["AAPL260619C00180000", "AAPL260619P00170000"])
    end

    test "tick/4 sends count", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/options/ticks/list"
        q = query(conn)
        assert q["symbol"] == "AAPL260619C00180000"
        assert q["count"] == "500"
        Req.Test.json(conn, %{"result" => []})
      end)

      assert {:ok, %{"result" => []}} = Option.tick(client, "AAPL260619C00180000", 500)
    end

    test "bars/4 drops nil options", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/options/bars/list"
        q = query(conn)
        assert q["timespan"] == "D"
        assert q["count"] == "30"
        refute Map.has_key?(q, "real_time_required")
        Req.Test.json(conn, %{"result" => []})
      end)

      Option.bars(client, "AAPL260619C00180000", "D", count: 30, real_time_required: nil)
    end
  end

  describe "futures" do
    test "snapshot/3 and depth/4 default US_FUTURES", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/snapshots/list"
        assert query(conn)["category"] == "US_FUTURES"
        assert query(conn)["symbols"] == "SILZ5,6BM6"
        Req.Test.json(conn, [])
      end)

      Futures.snapshot(client, ["SILZ5", "6BM6"])

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/depths/list"
        assert query(conn)["depth"] == "5"
        Req.Test.json(conn, %{})
      end)

      Futures.depth(client, "SILZ5", 5)
    end

    test "tick/4, bars/5 and footprint/4 send required params", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/ticks/list"
        assert query(conn)["count"] == "200"
        Req.Test.json(conn, %{})
      end)

      Futures.tick(client, "SILZ5", 200)

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/bars/list"
        q = query(conn)
        assert q["timespan"] == "M5"
        assert q["count"] == "100"
        refute Map.has_key?(q, "start_time")
        refute Map.has_key?(q, "end_time")
        Req.Test.json(conn, %{})
      end)

      Futures.bars(client, "SILZ5", "M5", 100)

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/footprints/list"
        assert query(conn)["timespan"] == "S15"
        Req.Test.json(conn, %{})
      end)

      Futures.footprint(client, "SILZ5", "S15")
    end

    test "bars/5 forwards start_time and end_time when provided", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/futures/bars/list"
        q = query(conn)
        assert q["start_time"] == "1767225600000"
        assert q["end_time"] == "1767312000000"
        Req.Test.json(conn, %{})
      end)

      Futures.bars(client, "SILZ5", "M5", 100,
        start_time: 1_767_225_600_000,
        end_time: 1_767_312_000_000
      )
    end
  end

  describe "crypto" do
    test "snapshot/3 and bars/4 default US_CRYPTO", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/crypto/snapshots/list"
        assert query(conn)["category"] == "US_CRYPTO"
        Req.Test.json(conn, [])
      end)

      Crypto.snapshot(client, "BTCUSD")

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/crypto/bars/list"
        q = query(conn)
        assert q["timespan"] == "M1"
        assert q["real_time_required"] == "false"
        refute Map.has_key?(q, "start_time")
        refute Map.has_key?(q, "end_time")
        Req.Test.json(conn, %{})
      end)

      Crypto.bars(client, "BTCUSD", "M1", real_time_required: "false")
    end

    test "bars/4 forwards start_time and end_time when provided", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/crypto/bars/list"
        q = query(conn)
        assert q["start_time"] == "1767225600000"
        assert q["end_time"] == "1767312000000"
        Req.Test.json(conn, %{})
      end)

      Crypto.bars(client, "BTCUSD", "D",
        start_time: 1_767_225_600_000,
        end_time: 1_767_312_000_000
      )
    end
  end

  describe "event contracts" do
    test "snapshot, depth, tick and bars default US_EVENT", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/event-contracts/snapshots/list"
        assert query(conn)["category"] == "US_EVENT"
        Req.Test.json(conn, [])
      end)

      Event.snapshot(client, "EVT-1")

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/event-contracts/depths/list"
        assert query(conn)["depth"] == "20"
        Req.Test.json(conn, %{})
      end)

      Event.depth(client, "EVT-1", depth: 20)

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/event-contracts/ticks/list"
        assert query(conn)["count"] == "50"
        Req.Test.json(conn, %{})
      end)

      Event.tick(client, "EVT-1", count: 50)

      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/event-contracts/bars/list"
        q = query(conn)
        assert q["timespan"] == "M15"
        refute Map.has_key?(q, "start_time")
        refute Map.has_key?(q, "end_time")
        Req.Test.json(conn, %{})
      end)

      Event.bars(client, "EVT-1", "M15")
    end

    test "bars/4 forwards start_time and end_time when provided", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/event-contracts/bars/list"
        q = query(conn)
        assert q["start_time"] == "1767225600000"
        assert q["end_time"] == "1767312000000"
        Req.Test.json(conn, %{})
      end)

      Event.bars(client, "EVT-1", "M15",
        start_time: 1_767_225_600_000,
        end_time: 1_767_312_000_000
      )
    end
  end

  test "asset-class defaults apply when opts are omitted", %{stub: stub, client: client} do
    calls = [
      {"/market-data/options/bars/list", "US_OPTION",
       fn -> Option.bars(client, "AAPL260619C00180000", "D") end},
      {"/market-data/crypto/bars/list", "US_CRYPTO",
       fn -> Crypto.bars(client, "BTCUSD", "D") end},
      {"/market-data/event-contracts/depths/list", "US_EVENT",
       fn -> Event.depth(client, "EVT-1") end},
      {"/market-data/event-contracts/ticks/list", "US_EVENT",
       fn -> Event.tick(client, "EVT-1") end}
    ]

    for {path, category, call} <- calls do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path
        assert URI.decode_query(conn.query_string)["category"] == category
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = call.()
    end
  end
end
