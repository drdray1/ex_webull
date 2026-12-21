defmodule ExWebull.NewsTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures

  setup do
    stub = :"news_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  test "summary/3 wraps a single category group and omits an unset lang", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "POST"
      assert conn.request_path == "/market-data/news/summaries/get"
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      payload = Jason.decode!(body)
      assert [%{"category" => "US_STOCK", "symbols" => ["AAPL"]}] = payload["category_symbols"]
      refute Map.has_key?(payload, "lang")
      Req.Test.json(conn, %{"summaries" => []})
    end)

    assert {:ok, %{"summaries" => []}} =
             ExWebull.News.summary(client, %{category: "US_STOCK", symbols: ["AAPL"]})
  end

  test "summary/3 forwards lang", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      assert Jason.decode!(body)["lang"] == "en"
      Req.Test.json(conn, %{})
    end)

    ExWebull.News.summary(client, [%{category: "US_STOCK", symbols: ["AAPL"]}], lang: "en")
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  describe "search/3" do
    test "hits the search path with only the required query param", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/market-data/news/search/list"
        assert query(conn) == %{"query" => "Starlink"}
        Req.Test.json(conn, %{"keyword" => "Starlink", "data" => [], "pagination_key" => "KEY-1"})
      end)

      assert {:ok, %{"pagination_key" => "KEY-1"}} = ExWebull.News.search(client, "Starlink")
    end

    test "hits the search path with query, sort, and size exactly as given", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/search/list"

        assert query(conn) == %{
                 "query" => "Starlink",
                 "size" => "10",
                 "sort" => "RELEVANCE"
               }

        Req.Test.json(conn, %{"data" => []})
      end)

      ExWebull.News.search(client, "Starlink", sort: "RELEVANCE", size: 10)
    end

    test "forwards start_date, end_date, and pagination_key when given", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/search/list"

        assert query(conn) == %{
                 "query" => "Starlink",
                 "start_date" => "20261201",
                 "end_date" => "20261208",
                 "size" => "100",
                 "sort" => "PUBLICATION_TIME",
                 "pagination_key" => "eyJ2IjoxfQ=="
               }

        Req.Test.json(conn, %{"data" => []})
      end)

      ExWebull.News.search(client, "Starlink",
        start_date: "20261201",
        end_date: "20261208",
        size: 100,
        sort: "PUBLICATION_TIME",
        pagination_key: "eyJ2IjoxfQ=="
      )
    end

    test "accepts the query as an option key", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/search/list"
        assert query(conn) == %{"query" => "Starlink"}
        Req.Test.json(conn, %{"data" => []})
      end)

      ExWebull.News.search(client, query: "Starlink")
    end

    test "raises ArgumentError when the query is missing", %{client: client} do
      assert_raise ArgumentError, ":query is required", fn -> ExWebull.News.search(client) end
      assert_raise ArgumentError, ":query is required", fn -> ExWebull.News.search(client, "") end

      assert_raise ArgumentError, ":query is required", fn ->
        ExWebull.News.search(client, query: nil)
      end

      assert_raise ArgumentError, ":query is required", fn ->
        ExWebull.News.search(client, 42, size: 5)
      end
    end
  end

  describe "stock_news/3" do
    test "hits the stock-news path with only the required ticker", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/market-data/news/stock-news/list"
        assert query(conn) == %{"ticker" => "TSLA"}
        Req.Test.json(conn, %{"symbol" => "TSLA", "data" => []})
      end)

      assert {:ok, %{"symbol" => "TSLA"}} = ExWebull.News.stock_news(client, "TSLA")
    end

    test "forwards size, sort, and pagination_key when given", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/stock-news/list"

        assert query(conn) == %{
                 "ticker" => "TSLA",
                 "size" => "50",
                 "sort" => "PUBLICATION_TIME",
                 "pagination_key" => "KEY-0"
               }

        Req.Test.json(conn, %{"data" => []})
      end)

      ExWebull.News.stock_news(client, "TSLA",
        size: 50,
        sort: "PUBLICATION_TIME",
        pagination_key: "KEY-0"
      )
    end

    test "accepts the ticker as an option key", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/stock-news/list"
        assert query(conn) == %{"ticker" => "TSLA"}
        Req.Test.json(conn, %{"data" => []})
      end)

      ExWebull.News.stock_news(client, ticker: "TSLA")
    end

    test "raises ArgumentError when the ticker is missing", %{client: client} do
      assert_raise ArgumentError, ":ticker is required", fn ->
        ExWebull.News.stock_news(client)
      end

      assert_raise ArgumentError, ":ticker is required", fn ->
        ExWebull.News.stock_news(client, "")
      end

      assert_raise ArgumentError, ":ticker is required", fn ->
        ExWebull.News.stock_news(client, ticker: nil)
      end
    end
  end

  describe "detail/2" do
    test "hits the detail path with the news_id and returns the full article", %{
      stub: stub,
      client: client
    } do
      article = %{
        "news_id" => "20261008-001",
        "title" => "NVIDIA Announces New AI Chip",
        "summary" => "NVIDIA unveiled its next-generation AI chip at GTC.",
        "content" => "NVIDIA announced ...",
        "author" => "Jane Doe",
        "publish_time" => "2026-10-08T09:30:00.000-04:00",
        "source" => "Reuters",
        "related_symbols" => ["NVDA", "AMD"],
        "url" => "https://www.example.com/news/nvidia-ai-chip"
      }

      Req.Test.expect(stub, fn conn ->
        assert conn.method == "GET"
        assert conn.request_path == "/market-data/news/detail/get"
        assert query(conn) == %{"news_id" => "20261008-001"}
        Req.Test.json(conn, article)
      end)

      assert {:ok, ^article} = ExWebull.News.detail(client, "20261008-001")
    end

    test "accepts the news_id as an option key", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.request_path == "/market-data/news/detail/get"
        assert query(conn) == %{"news_id" => "20261008-001"}
        Req.Test.json(conn, %{"news_id" => "20261008-001"})
      end)

      ExWebull.News.detail(client, news_id: "20261008-001")
    end

    test "raises ArgumentError when the news_id is missing", %{client: client} do
      assert_raise ArgumentError, ":news_id is required", fn -> ExWebull.News.detail(client) end

      assert_raise ArgumentError, ":news_id is required", fn ->
        ExWebull.News.detail(client, "")
      end

      assert_raise ArgumentError, ":news_id is required", fn ->
        ExWebull.News.detail(client, news_id: nil)
      end
    end
  end

  test "search_news/3 and news_detail/2 alias search/3 and detail/2", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/news/search/list"
      assert query(conn) == %{"query" => "Starlink"}
      Req.Test.json(conn, %{"data" => []})
    end)

    ExWebull.News.search_news(client, "Starlink")

    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/news/detail/get"
      assert query(conn) == %{"news_id" => "20261008-001"}
      Req.Test.json(conn, %{"news_id" => "20261008-001"})
    end)

    ExWebull.News.news_detail(client, "20261008-001")

    # The no-argument forms generated by the defaults raise the same
    # ArgumentError on the primaries and the aliases alike.
    assert_raise ArgumentError, ":query is required", fn -> ExWebull.News.search_news(client) end

    assert_raise ArgumentError, ":news_id is required", fn ->
      ExWebull.News.news_detail(client)
    end

    assert_raise ArgumentError, ":ticker is required", fn -> ExWebull.News.stock_news(client) end
  end
end
