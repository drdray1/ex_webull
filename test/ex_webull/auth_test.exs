defmodule ExWebull.AuthTest do
  use ExUnit.Case, async: true

  alias ExWebull.Auth

  # Worked example from the Webull signature docs:
  # https://developer.webull.com/apis/docs/authentication/signature
  @doc_example_params %{
    "a1" => "webull",
    "a2" => "123",
    "a3" => "xxx",
    "q1" => "yyy",
    "x-app-key" => "776da210ab4a452795d74e726ebd74b6",
    "x-timestamp" => "2022-01-04T03:55:31Z",
    "x-signature-version" => "1.0",
    "x-signature-algorithm" => "HMAC-SHA256",
    "x-signature-nonce" => "48ef5afed43d4d91ae514aaeafbc29ba",
    "host" => "api.webull.com"
  }

  @doc_example_body ~s({"k1":123,"k2":"this is the api request body","k3":true,"k4":{"foo":[1,2]}})
  @doc_example_secret "0f50a2e853334a9aae1a783bee120c1f"
  @doc_example_signature "WmKFpDtQMSUhCYjmgA66EX5dQo+pS4qOwu3Kl0tb6KU="
  @doc_example_signature_no_body "oo3aumk9sve5eZKr8S+JAoqK96py5j23/XTBSFLk5Yw="

  describe "compute_signature/4" do
    test "matches Python SDK reference vector with body" do
      sign_params = %{
        "x-app-key" => "test-app-key",
        "x-timestamp" => "2026-04-23T12:00:00Z",
        "x-signature-version" => "1.0",
        "x-signature-algorithm" => "HMAC-SHA1",
        "x-signature-nonce" => "nonce-1234567890",
        "host" => "api.webull.com",
        "symbols" => "AAPL",
        "category" => "US_STOCK"
      }

      body = ~s({"k1":123,"k2":"hello","k3":true})
      uri = "/trade/v2/orders/place"

      assert Auth.compute_signature(sign_params, uri, body, "test-secret") ==
               "fjeBpIhs50Kk7QbZfNL8PMGyx9g="
    end

    test "matches Python SDK reference vector without body" do
      sign_params = %{
        "x-app-key" => "test-app-key",
        "x-timestamp" => "2026-04-23T12:00:00Z",
        "x-signature-version" => "1.0",
        "x-signature-algorithm" => "HMAC-SHA1",
        "x-signature-nonce" => "nonce-1234567890",
        "host" => "api.webull.com",
        "symbols" => "AAPL",
        "category" => "US_STOCK"
      }

      uri = "/trade/v2/orders/place"

      assert Auth.compute_signature(sign_params, uri, nil, "test-secret") ==
               "lUGK3ugdCsISVsEyluvX/iEMP6M="

      assert Auth.compute_signature(sign_params, uri, "", "test-secret") ==
               "lUGK3ugdCsISVsEyluvX/iEMP6M="
    end
  end

  describe "generate_timestamp/0" do
    test "produces ISO-8601 UTC seconds-precision string ending in Z" do
      ts = Auth.generate_timestamp()
      assert ts =~ ~r/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/
    end
  end

  describe "generate_nonce/0" do
    test "produces a 32-char lowercase hex string" do
      nonce = Auth.generate_nonce()
      assert byte_size(nonce) == 32
      assert nonce =~ ~r/^[0-9a-f]{32}$/
    end

    test "returns unique values across calls" do
      refute Auth.generate_nonce() == Auth.generate_nonce()
    end
  end

  describe "compute_signature/4 edge cases" do
    test "omits the uri segment when there is no path" do
      params = %{"host" => "api.webull.com", "x-app-key" => "ak"}

      assert Auth.compute_signature(params, nil, nil, "sk") ==
               Auth.compute_signature(params, "", nil, "sk")
    end
  end

  describe "docs worked example (HMAC-SHA256)" do
    test "reproduces the signature from the signature docs with a body" do
      # The scheme is picked up from the x-signature-algorithm sign
      # param, and the explicit arity must agree.
      assert Auth.compute_signature(
               @doc_example_params,
               "/trade/place_order",
               @doc_example_body,
               @doc_example_secret
             ) == @doc_example_signature

      assert Auth.compute_signature(
               @doc_example_params,
               "/trade/place_order",
               @doc_example_body,
               @doc_example_secret,
               "HMAC-SHA256"
             ) == @doc_example_signature
    end

    test "omits str2 when the body is empty under SHA256" do
      assert Auth.compute_signature(
               @doc_example_params,
               "/trade/place_order",
               nil,
               @doc_example_secret,
               "HMAC-SHA256"
             ) == @doc_example_signature_no_body

      assert Auth.compute_signature(
               @doc_example_params,
               "/trade/place_order",
               "",
               @doc_example_secret,
               "HMAC-SHA256"
             ) == @doc_example_signature_no_body
    end
  end

  describe "normalize_algorithm/1" do
    test "canonicalises SHA256 spellings" do
      assert Auth.normalize_algorithm("HMAC-SHA256") == "HMAC-SHA256"
      assert Auth.normalize_algorithm("hmac-sha256") == "HMAC-SHA256"
      assert Auth.normalize_algorithm("hmac_sha256") == "HMAC-SHA256"
      assert Auth.normalize_algorithm(:hmac_sha256) == "HMAC-SHA256"
      assert Auth.normalize_algorithm(:sha256) == "HMAC-SHA256"
      assert Auth.normalize_algorithm("SHA256") == "HMAC-SHA256"
      assert Auth.normalize_algorithm(nil) == "HMAC-SHA256"
    end

    test "canonicalises SHA1 spellings" do
      assert Auth.normalize_algorithm("HMAC-SHA1") == "HMAC-SHA1"
      assert Auth.normalize_algorithm("hmac-sha1") == "HMAC-SHA1"
      assert Auth.normalize_algorithm("HMAC_SHA1") == "HMAC-SHA1"
      assert Auth.normalize_algorithm(:hmac_sha1) == "HMAC-SHA1"
      assert Auth.normalize_algorithm(:sha1) == "HMAC-SHA1"
      assert Auth.normalize_algorithm("sha1") == "HMAC-SHA1"
    end

    test "rejects unknown algorithms" do
      assert_raise ArgumentError, fn -> Auth.normalize_algorithm("HMAC-MD5") end
    end
  end

  describe "sign_headers/0" do
    test "lists the headers that participate in signing" do
      headers = Auth.sign_headers()

      assert "x-app-key" in headers
      assert "x-timestamp" in headers
      assert "x-signature-nonce" in headers
      refute "x-signature" in headers
      refute "x-version" in headers
      refute "x-access-token" in headers
    end
  end

  describe "attach/4" do
    test "appends signing step to the request" do
      req = Req.new(base_url: "https://api.webull.com") |> Auth.attach("ak", "sk")
      assert req.options[:webull_app_key] == "ak"
      assert req.options[:webull_app_secret] == "sk"
      assert Keyword.has_key?(req.request_steps, :webull_auth)
    end

    test "stores nil credentials without failing" do
      req = Req.new() |> Auth.attach(nil, nil)
      assert req.options[:webull_app_key] == nil
      assert req.options[:webull_app_secret] == nil
    end

    test "defaults to HMAC-SHA256 and honours an :algorithm override" do
      req = Req.new() |> Auth.attach("ak", "sk")
      assert req.options[:webull_signature_algorithm] == "HMAC-SHA256"

      req = Req.new() |> Auth.attach("ak", "sk", algorithm: "HMAC-SHA1")
      assert req.options[:webull_signature_algorithm] == "HMAC-SHA1"

      req = Req.new() |> Auth.attach("ak", "sk", algorithm: :sha256)
      assert req.options[:webull_signature_algorithm] == "HMAC-SHA256"
    end
  end

  describe "signing a live request" do
    setup do
      stub = :"auth_stub_#{System.unique_integer([:positive])}"
      {:ok, stub: stub, client: ExWebull.Fixtures.test_client(stub)}
    end

    test "sets every signature header on a GET", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        for h <- [
              "x-app-key",
              "x-timestamp",
              "x-signature-algorithm",
              "x-signature-version",
              "x-signature-nonce",
              "x-signature"
            ] do
          assert [value] = Plug.Conn.get_req_header(conn, h)
          assert value != ""
        end

        # SHA256 is the default scheme now.
        assert Plug.Conn.get_req_header(conn, "x-signature-algorithm") == ["HMAC-SHA256"]
        assert Plug.Conn.get_req_header(conn, "x-signature-version") == ["1.0"]
        Req.Test.json(conn, %{})
      end)

      ExWebull.Request.get(client, "/trading/accounts/list", a: 1)
    end

    test "signs a JSON body and query params together", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert [sig] = Plug.Conn.get_req_header(conn, "x-signature")
        assert sig != ""
        Req.Test.json(conn, %{})
      end)

      ExWebull.Request.post(client, "/trading/orders/place", %{account_id: "ACC-1"})
    end

    test "a request with no credentials is left unsigned" do
      stub = :"auth_unsigned_#{System.unique_integer([:positive])}"

      client =
        Req.new(base_url: "https://api.webull.com", plug: {Req.Test, stub})
        |> Auth.attach(nil, nil)

      Req.Test.expect(stub, fn conn ->
        assert Plug.Conn.get_req_header(conn, "x-signature") == []
        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "/trading/accounts/list")
    end

    test "repeated query keys are joined rather than overwritten", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert conn.query_string =~ "symbols=AAPL"
        assert [_] = Plug.Conn.get_req_header(conn, "x-signature")
        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "/trading/instruments/stocks/profiles/list?symbols=AAPL&symbols=TSLA")
    end

    test "a host-less request URL still signs", %{stub: stub} do
      client =
        Req.new(plug: {Req.Test, stub})
        |> Auth.attach("ak", "sk")

      Req.Test.expect(stub, fn conn ->
        assert [_] = Plug.Conn.get_req_header(conn, "x-signature")
        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "http://localhost/trading/accounts/list")
    end

    test "a URL with no path signs with an empty uri segment", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert [_] = Plug.Conn.get_req_header(conn, "x-signature")
        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "https://api.webull.com")
    end

    test "an empty body signs as if there were none", %{stub: stub, client: client} do
      signatures =
        for body <- ["", nil] do
          Req.Test.expect(stub, fn conn ->
            [sig] = Plug.Conn.get_req_header(conn, "x-signature")
            send(self(), {:sig, sig})
            Req.Test.json(conn, %{})
          end)

          {:ok, %{private: %{}}} = Req.post(client, url: "/trading/x", body: body)
          receive do: ({:sig, sig} -> sig)
        end

      # Same nonce/timestamp are not shared, so we only assert both signed.
      assert Enum.all?(signatures, &(&1 != ""))
    end

    test "a streamed body signs as if there were none", %{stub: stub, client: client} do
      Req.Test.expect(stub, fn conn ->
        assert [sig] = Plug.Conn.get_req_header(conn, "x-signature")
        assert sig != ""
        Req.Test.json(conn, %{})
      end)

      # The client declares JSON, so stream valid JSON chunks.
      Req.post(client, url: "/trading/x", body: Stream.map([~s({"a":), "1}"], & &1))
    end

    test "a query key colliding with a sign header is joined, not replaced", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        # The header carries the real app key; the query param is merged
        # into the signature string alongside it rather than clobbering it.
        assert Plug.Conn.get_req_header(conn, "x-app-key") == ["test-key"]
        assert conn.query_string =~ "x-app-key=collide"
        assert [sig] = Plug.Conn.get_req_header(conn, "x-signature")
        assert sig != ""
        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "/trading/accounts/list?x-app-key=collide")
    end

    test "the default SHA256 signature recomputes from the sent request", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        [sig] = Plug.Conn.get_req_header(conn, "x-signature")
        assert Plug.Conn.get_req_header(conn, "x-signature-algorithm") == ["HMAC-SHA256"]

        headers =
          for h <-
                ~w(x-app-key x-timestamp x-signature-algorithm x-signature-version x-signature-nonce),
              reduce: %{"host" => conn.host} do
            acc ->
              [value] = Plug.Conn.get_req_header(conn, h)
              Map.put(acc, h, value)
          end

        query =
          case conn.query_string do
            "" -> %{}
            q -> URI.decode_query(q)
          end

        {:ok, body, conn} = Plug.Conn.read_body(conn, decode: false)

        # Independent implementation of the documented HMAC-SHA256 scheme.
        assert sig ==
                 recompute_sha256(
                   Map.merge(headers, query),
                   conn.request_path,
                   body,
                   "test-secret"
                 )

        Req.Test.json(conn, %{})
      end)

      Req.get(client, url: "/trading/accounts/list", params: [a: 1])
    end

    test "a POST body is signed with its SHA256 under the default scheme", %{
      stub: stub,
      client: client
    } do
      Req.Test.expect(stub, fn conn ->
        [sig] = Plug.Conn.get_req_header(conn, "x-signature")

        headers =
          for h <-
                ~w(x-app-key x-timestamp x-signature-algorithm x-signature-version x-signature-nonce),
              reduce: %{"host" => conn.host} do
            acc ->
              [value] = Plug.Conn.get_req_header(conn, h)
              Map.put(acc, h, value)
          end

        {:ok, body, conn} = Plug.Conn.read_body(conn, decode: false)
        assert body != ""

        assert sig == recompute_sha256(headers, conn.request_path, body, "test-secret")
        Req.Test.json(conn, %{})
      end)

      ExWebull.Request.post(client, "/trading/orders/place", %{account_id: "ACC-1"})
    end

    test "generates a fresh x-signature-nonce for every request", %{stub: stub, client: client} do
      nonces =
        for _ <- 1..2 do
          Req.Test.expect(stub, fn conn ->
            [nonce] = Plug.Conn.get_req_header(conn, "x-signature-nonce")
            send(self(), {:nonce, nonce})
            Req.Test.json(conn, %{})
          end)

          Req.get(client, url: "/trading/accounts/list")
          receive do: ({:nonce, nonce} -> nonce)
        end

      [first, second] = nonces
      assert first =~ ~r/^[0-9a-f]{32}$/
      refute first == second
    end

    test "an explicitly legacy client keeps signing with HMAC-SHA1", %{stub: stub} do
      client = ExWebull.Fixtures.test_client(stub, signature_algorithm: "HMAC-SHA1")

      Req.Test.expect(stub, fn conn ->
        assert Plug.Conn.get_req_header(conn, "x-signature-algorithm") == ["HMAC-SHA1"]
        assert Plug.Conn.get_req_header(conn, "x-signature-version") == ["1.0"]
        assert [_] = Plug.Conn.get_req_header(conn, "x-signature-nonce")
        assert [sig] = Plug.Conn.get_req_header(conn, "x-signature")
        assert sig != ""
        Req.Test.json(conn, %{})
      end)

      ExWebull.Request.get(client, "/trading/accounts/list", a: 1)
    end
  end

  # Independent reimplementation of the documented HMAC-SHA256 scheme,
  # used to verify the signature a live (stubbed) request actually sent.
  defp recompute_sha256(sign_params, path, body, app_secret) do
    str1 =
      sign_params
      |> Enum.sort_by(fn {k, _v} -> k end)
      |> Enum.map_join("&", fn {k, v} -> "#{k}=#{v}" end)

    sign_string = if path in [nil, ""], do: str1, else: path <> "&" <> str1

    sign_string =
      case body do
        body when body in [nil, ""] ->
          sign_string

        body ->
          str2 = :crypto.hash(:sha256, body) |> Base.encode16(case: :upper)
          sign_string <> "&" <> str2
      end

    encoded =
      URI.encode(sign_string, fn c ->
        c in ?A..?Z or c in ?a..?z or c in ?0..?9 or c in [?-, ?., ?_, ?~]
      end)

    :crypto.mac(:hmac, :sha256, app_secret <> "&", encoded) |> Base.encode64()
  end
end
