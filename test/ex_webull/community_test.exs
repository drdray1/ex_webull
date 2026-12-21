defmodule ExWebull.CommunityTest do
  use ExUnit.Case, async: true

  import ExWebull.Fixtures
  alias ExWebull.Community

  setup do
    stub = :"community_stub_#{System.unique_integer([:positive])}"
    {:ok, stub: stub, client: test_client(stub)}
  end

  defp query(conn), do: URI.decode_query(conn.query_string)

  describe "create_post/4" do
    test "POSTs title, content, images, and symbols to the create path", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "POST"
        assert conn.request_path == "/market-data/communities/posts/create"
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)

        assert payload["title"] == "Why TSLA still matters"
        assert payload["content"] == "A long post body about TSLA."

        assert payload["images"] == [
                 "https://example.com/chart.png",
                 "https://example.com/quote.png"
               ]

        assert payload["symbols"] == ["TSLA", "NVDA"]
        Req.Test.json(conn, %{"post_id" => "POST-1"})
      end)

      assert {:ok, %{"post_id" => "POST-1"}} =
               Community.create_post(
                 client,
                 "Why TSLA still matters",
                 "A long post body about TSLA.",
                 images: [
                   "https://example.com/chart.png",
                   "https://example.com/quote.png"
                 ],
                 symbols: ["TSLA", "NVDA"]
               )
    end

    test "sends only title and content when attachments are omitted", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body) == %{"title" => "T", "content" => "C"}
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = Community.create_post(client, "T", "C")
    end

    test "accepts title, content, images, and symbols as an attribute map", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)

        assert payload["title"] == "T"
        assert payload["content"] == "C"
        assert payload["images"] == ["https://example.com/a.png"]
        assert payload["symbols"] == ["AAPL"]
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} =
               Community.create_post(client, %{
                 title: "T",
                 content: "C",
                 images: ["https://example.com/a.png"],
                 symbols: ["AAPL"]
               })
    end

    test "raises when :title is missing or blank", %{client: client} do
      assert_raise ArgumentError, ~r/:title/, fn -> Community.create_post(client, nil, "C") end
      assert_raise ArgumentError, ~r/:title/, fn -> Community.create_post(client, "", "C") end
      assert_raise ArgumentError, ~r/:title/, fn -> Community.create_post(client) end
    end

    test "raises when :content is missing or blank", %{client: client} do
      assert_raise ArgumentError, ~r/:content/, fn -> Community.create_post(client, "T") end
      assert_raise ArgumentError, ~r/:content/, fn -> Community.create_post(client, "T", "  ") end

      assert_raise ArgumentError, ~r/:content/, fn ->
        Community.create_post(client, %{title: "T"})
      end
    end
  end

  describe "create_comment/3" do
    test "POSTs post_id with optional content, images, and parent id", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        assert conn.method == "POST"
        assert conn.request_path == "/market-data/communities/comments/create"
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)

        assert payload["post_id"] == "POST-1"
        assert payload["content"] == "Nice write-up"
        assert payload["images"] == ["https://example.com/c.png"]
        assert payload["parent_comment_id"] == "COMMENT-9"
        Req.Test.json(conn, %{"comment_id" => "COMMENT-2"})
      end)

      assert {:ok, %{"comment_id" => "COMMENT-2"}} =
               Community.create_comment(client, "POST-1",
                 content: "Nice write-up",
                 images: ["https://example.com/c.png"],
                 parent_comment_id: "COMMENT-9"
               )
    end

    test "sends only post_id when everything else is omitted", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        assert Jason.decode!(body) == %{"post_id" => "POST-1"}
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} = Community.create_comment(client, "POST-1")
    end

    test "accepts post_id, content, and parent_comment_id as an attribute map", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        payload = Jason.decode!(body)

        assert payload["post_id"] == "POST-1"
        assert payload["content"] == "Reply text"
        assert payload["parent_comment_id"] == "COMMENT-9"
        refute Map.has_key?(payload, "images")
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _} =
               Community.create_comment(client, %{
                 post_id: "POST-1",
                 content: "Reply text",
                 parent_comment_id: "COMMENT-9"
               })
    end

    test "raises when :post_id is missing or blank", %{client: client} do
      assert_raise ArgumentError, ~r/:post_id/, fn -> Community.create_comment(client) end
      assert_raise ArgumentError, ~r/:post_id/, fn -> Community.create_comment(client, "") end

      assert_raise ArgumentError, ~r/:post_id/, fn ->
        Community.create_comment(client, %{content: "orphan"})
      end
    end
  end

  test "stock_rankings/1 hits the hot-ticker path with no query parameters", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.method == "GET"
      assert conn.request_path == "/market-data/communities/stock-rankings/list"
      assert conn.query_string == ""
      Req.Test.json(conn, %{"rankings" => [%{"symbol" => "TSLA"}]})
    end)

    assert {:ok, %{"rankings" => [%{"symbol" => "TSLA"}]}} = Community.stock_rankings(client)
  end

  test "posts_by_symbol/2 forwards symbol, size, sort, and pagination_key", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/communities/posts/symbols/list"
      q = query(conn)

      assert q["symbol"] == "TSLA"
      assert q["size"] == "50"
      assert q["sort"] == "MOST_LIKES"
      assert q["pagination_key"] == "PAGE-2"
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} =
             Community.posts_by_symbol(client,
               symbol: "TSLA",
               size: 50,
               sort: "MOST_LIKES",
               pagination_key: "PAGE-2"
             )
  end

  test "posts_by_symbol/2 sends no query parameters when options are omitted", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.query_string == ""
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} = Community.posts_by_symbol(client)
  end

  test "post_detail/2 fetches by :post_id", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/communities/posts/get"
      q = query(conn)

      assert q["post_id"] == "POST-1"
      refute Map.has_key?(q, "post_key")
      Req.Test.json(conn, %{"post_id" => "POST-1"})
    end)

    assert {:ok, _} = Community.post_detail(client, post_id: "POST-1")
  end

  test "post_detail/2 fetches by :post_key", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/communities/posts/get"
      q = query(conn)

      assert q["post_key"] == "KEY-1"
      refute Map.has_key?(q, "post_id")
      Req.Test.json(conn, %{})
    end)

    assert {:ok, _} = Community.post_detail(client, post_key: "KEY-1")
  end

  test "post_detail/2 accepts a bare post id as shorthand for :post_id", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      q = URI.decode_query(conn.query_string)
      assert q["post_id"] == "POST-1"
      Req.Test.json(conn, %{})
    end)

    assert {:ok, _} = Community.post_detail(client, "POST-1")
  end

  test "post_detail/2 raises when neither :post_id nor :post_key is given", %{client: client} do
    assert_raise ArgumentError, ~r/:post_id/, fn -> Community.post_detail(client) end
    assert_raise ArgumentError, ~r/:post_key/, fn -> Community.post_detail(client, []) end
    assert_raise ArgumentError, ~r/at least one/, fn -> Community.post_detail(client, nil) end

    assert_raise ArgumentError, fn ->
      Community.post_detail(client, post_id: nil, post_key: "")
    end
  end

  test "my_posts/2 forwards size and pagination_key", %{stub: stub, client: client} do
    Req.Test.expect(stub, fn conn ->
      assert conn.request_path == "/market-data/communities/my-posts/list"
      q = query(conn)

      assert q["size"] == "50"
      assert q["pagination_key"] == "PAGE-2"
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} = Community.my_posts(client, size: 50, pagination_key: "PAGE-2")
  end

  test "my_posts/2 sends no query parameters when options are omitted", %{
    stub: stub,
    client: client
  } do
    Req.Test.expect(stub, fn conn ->
      assert conn.query_string == ""
      Req.Test.json(conn, [])
    end)

    assert {:ok, _} = Community.my_posts(client)
  end
end
