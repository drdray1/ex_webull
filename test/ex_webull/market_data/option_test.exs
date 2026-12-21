defmodule ExWebull.MarketData.OptionTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.MarketData.Option

  setup do
    stub = :"md_option_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  @call "AAPL260619C00180000"
  @put "AAPL260619P00170000"

  test "snapshot/3 joins symbols and defaults category", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/options/snapshots/list"
      q = query(conn)
      assert q["symbols"] == "#{@call},#{@put}"
      assert q["category"] == "US_OPTION"
      Req.Test.json(conn, [%{"symbol" => @call, "price" => "4.35", "delta" => "0.55"}])
    end)

    assert {:ok, [%{"price" => "4.35"}]} = Option.snapshot(client, [@call, @put])
  end

  test "tick/4 forwards the symbol and count and defaults category", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/options/ticks/list"
      q = query(conn)
      assert q["symbol"] == @call
      assert q["count"] == "300"
      assert q["category"] == "US_OPTION"
      Req.Test.json(conn, [])
    end)

    assert {:ok, []} = Option.tick(client, @call, 300)
  end

  test "bars/4 joins symbols and forwards timespan, count, and real_time_required", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/options/bars/list"
      q = query(conn)
      assert q["symbols"] == "#{@call},#{@put}"
      assert q["timespan"] == "M5"
      assert q["count"] == "30"
      assert q["real_time_required"] == "true"
      assert q["category"] == "US_OPTION"
      Req.Test.json(conn, %{"result" => []})
    end)

    expected_opts = [count: 30, real_time_required: "true"]

    assert {:ok, %{"result" => []}} = Option.bars(client, [@call, @put], "M5", expected_opts)
  end

  test "bars/4 omits the optional parameters when they are not given", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      q = query(conn)
      assert q["timespan"] == "D"
      assert q["category"] == "US_OPTION"
      refute Map.has_key?(q, "count")
      refute Map.has_key?(q, "real_time_required")
      refute Map.has_key?(q, "start_time")
      refute Map.has_key?(q, "end_time")
      Req.Test.json(conn, %{})
    end)

    assert {:ok, _} = Option.bars(client, @call, "D")
  end

  test "bars/4 forwards start_time and end_time when provided", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/options/bars/list"
      q = query(conn)
      assert q["start_time"] == "1767225600000"
      assert q["end_time"] == "1767312000000"
      refute Map.has_key?(q, "count")
      Req.Test.json(conn, %{"result" => []})
    end)

    assert {:ok, %{"result" => []}} =
             Option.bars(client, @call, "D",
               start_time: 1_767_225_600_000,
               end_time: 1_767_312_000_000
             )
  end

  test "every function applies US_OPTION defaults when opts are omitted", %{
    stub: stub,
    client: client
  } do
    calls = [
      {"/market-data/options/snapshots/list", fn -> Option.snapshot(client, @call) end},
      {"/market-data/options/ticks/list", fn -> Option.tick(client, @call, 30) end},
      {"/market-data/options/bars/list", fn -> Option.bars(client, @call, "D") end}
    ]

    for {path, call} <- calls do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == path
        assert URI.decode_query(conn.query_string)["category"] == "US_OPTION"
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = call.()
    end
  end

  describe "error passthrough" do
    test "every function surfaces the client's tagged error tuple", %{
      stub: stub,
      client: client
    } do
      calls = [
        fn -> Option.snapshot(client, @call) end,
        fn -> Option.tick(client, @call, 30) end,
        fn -> Option.bars(client, @call, "D") end
      ]

      for call <- calls do
        Req.Test.expect(stub, fn conn ->
          conn
          |> Plug.Conn.put_status(417)
          |> Req.Test.json(%{"error_code" => "ILLEGAL_PARAMETER"})
        end)

        assert call.() == {:error, {:api_error, 417, %{"error_code" => "ILLEGAL_PARAMETER"}}}
      end
    end

    test "entitlement failures surface as forbidden with the error body", %{
      stub: stub,
      client: client
    } do
      body = %{"error_code" => "MARKET_DATA_NOT_SUBSCRIBED"}

      Req.Test.expect(stub, fn conn ->
        conn
        |> Plug.Conn.put_status(403)
        |> Req.Test.json(body)
      end)

      assert Option.snapshot(client, @call) == {:error, {:forbidden, body}}
    end
  end
end
