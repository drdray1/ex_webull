defmodule ExWebull.ClientTest do
  use ExUnit.Case, async: true

  alias ExWebull.Client

  defp header(req, name), do: Req.Request.get_header(req, name)

  describe "new/3" do
    test "returns a Req.Request with the configured base url" do
      req = Client.new("ak", "sk")
      assert %Req.Request{} = req
      assert req.options.base_url == Client.base_url()
    end

    test "honors a :base_url override" do
      req = Client.new("ak", "sk", base_url: "https://example.test")
      assert req.options.base_url == "https://example.test"
    end

    test "sends x-version v3 by default and honours an override" do
      assert header(Client.new("ak", "sk"), "x-version") == ["v3"]
      assert header(Client.new("ak", "sk", api_version: "v2"), "x-version") == ["v2"]
    end

    test "sets x-access-token only when one is given" do
      assert header(Client.new("ak", "sk"), "x-access-token") == []
      assert header(Client.new("ak", "sk", access_token: "TKN"), "x-access-token") == ["TKN"]
    end

    test "defaults to 3 transient retries with exponential backoff" do
      req = Client.new("ak", "sk")
      assert req.options.retry == :transient
      assert req.options.max_retries == 3

      delay = req.options.retry_delay
      assert delay.(0) == 500
      assert delay.(1) == 1000
      assert delay.(2) == 2000
    end

    test "honors :max_retries and :retry_delay overrides" do
      req = Client.new("ak", "sk", max_retries: 1, retry_delay: fn _ -> 0 end)
      assert req.options.max_retries == 1
      assert req.options.retry_delay.(0) == 0
      assert req.options.retry_delay.(7) == 0
    end

    test "a :max_retries override caps how often a 500 is retried" do
      stub = :"client_retry_stub_#{System.unique_integer([:positive])}"
      attempts = :counters.new(1, [])

      Req.Test.stub(stub, fn conn ->
        :counters.add(attempts, 1, 1)
        Plug.Conn.send_resp(conn, 500, "boom")
      end)

      client =
        Client.new("ak", "sk",
          plug: {Req.Test, stub},
          max_retries: 1,
          retry_delay: fn _ -> 0 end
        )

      assert {:error, {:api_error, 500, _}} = ExWebull.Request.get(client, "/boom")
      # One initial attempt plus a single retry.
      assert :counters.get(attempts, 1) == 2
    end
  end

  describe "new_market_data/3" do
    test "points at the market data host" do
      req = Client.new_market_data("ak", "sk")
      assert req.options.base_url == Client.market_data_base_url()
      assert req.options.base_url != Client.base_url()
    end

    test "an explicit base_url still wins" do
      req = Client.new_market_data("ak", "sk", base_url: "https://example.test")
      assert req.options.base_url == "https://example.test"
    end
  end

  describe "config getters" do
    test "base_url/0 returns the configured value" do
      assert Client.base_url() == "https://api.webull.com"
    end

    test "region/0 returns the configured region" do
      assert Client.region() == "US"
    end

    test "market_data_base_url/0 returns the configured value" do
      assert Client.market_data_base_url() == "https://broker-api.webull.com"
    end

    test "mqtt_endpoint/0 returns host/port tuple" do
      assert {"data-api.webull.com", 1883} = Client.mqtt_endpoint()
    end

    test "trade_events_endpoint/0 returns host/port tuple" do
      assert {"events-api.webull.com", 443} = Client.trade_events_endpoint()
    end

    test "trade_events_sse_url/0 returns the default SSE endpoint" do
      assert Client.trade_events_sse_url() == "https://events-api.webull.com/subscribe/sse"
    end

    # Single test on purpose: like the timeout test below, the config
    # override and the default assertion would race each other if split
    # across async tests sharing one env key.
    test "trade_events_sse_url/0 and events_transport/0 read config overrides" do
      previous = Application.get_env(:ex_webull, :config, [])

      assert Client.events_transport() == :grpc

      Application.put_env(
        :ex_webull,
        :config,
        previous
        |> Keyword.put(
          :trade_events_sse_url,
          "https://events-api.sandbox.webull.com/subscribe/sse"
        )
        |> Keyword.put(:events_transport, :sse)
      )

      try do
        assert Client.trade_events_sse_url() ==
                 "https://events-api.sandbox.webull.com/subscribe/sse"

        assert Client.events_transport() == :sse
      after
        Application.put_env(:ex_webull, :config, previous)
      end
    end

    # Single test on purpose: the config override and the default assertion
    # would race each other if split across async tests sharing one env key.
    test "timeout/0 defaults to 30s, and config :ex_webull, :config, :timeout overrides it" do
      previous = Application.get_env(:ex_webull, :config, [])

      assert Client.timeout() == 30_000
      assert Client.new("ak", "sk").options.receive_timeout == 30_000

      # A per-client :receive_timeout still wins over the default.
      assert Client.new("ak", "sk", receive_timeout: 1_000).options.receive_timeout == 1_000

      Application.put_env(:ex_webull, :config, Keyword.put(previous, :timeout, 5_000))

      try do
        assert Client.timeout() == 5_000
        assert Client.new("ak", "sk").options.receive_timeout == 5_000
      after
        Application.put_env(:ex_webull, :config, previous)
      end
    end

    # NOTE: the :signature_algorithm config-override test lives in its own
    # (sync) module below: it mutates the shared env key this module's
    # async siblings read, so it must not run concurrently with them.
  end

  describe "handle_response/1" do
    defp resp(status, body \\ %{}), do: %Req.Response{status: status, body: body}

    test "2xx returns {:ok, body}" do
      assert {:ok, %{"a" => 1}} = Client.handle_response({:ok, resp(200, %{"a" => 1})})
      assert {:ok, _} = Client.handle_response({:ok, resp(299)})
    end

    test "401 -> :unauthorized" do
      assert {:error, {:unauthorized, _}} = Client.handle_response({:ok, resp(401)})
    end

    test "403 -> :forbidden" do
      assert {:error, {:forbidden, _}} = Client.handle_response({:ok, resp(403)})
    end

    test "404 -> :not_found" do
      assert {:error, {:not_found, _}} = Client.handle_response({:ok, resp(404)})
    end

    test "429 -> :rate_limited" do
      assert {:error, {:rate_limited, _}} = Client.handle_response({:ok, resp(429)})
    end

    test "other 4xx/5xx -> :api_error with status" do
      assert {:error, {:api_error, 400, _}} = Client.handle_response({:ok, resp(400)})
      assert {:error, {:api_error, 500, _}} = Client.handle_response({:ok, resp(500)})
    end

    test "transport error -> :connection_error" do
      assert {:error, {:connection_error, :timeout}} =
               Client.handle_response({:error, :timeout})
    end
  end
end

# Sync on purpose (documented exception to the async rule): this test flips
# the shared `:ex_webull, :config` env key `:signature_algorithm`, which
# async modules such as ExWebull.AuthTest read whenever they build a test
# client. Running concurrently with them could make those clients sign with
# HMAC-SHA1 for the duration of the window and break their `["HMAC-SHA256"]`
# header assertions, so the env mutation must not race.
defmodule ExWebull.ClientSignatureAlgorithmConfigTest do
  use ExUnit.Case, async: false

  alias ExWebull.Client

  test "signature_algorithm/0 defaults to HMAC-SHA256 and is configurable" do
    previous = Application.get_env(:ex_webull, :config, [])

    assert Client.signature_algorithm() == "HMAC-SHA256"

    assert Client.new("ak", "sk").options[:webull_signature_algorithm] == "HMAC-SHA256"

    # A per-client :signature_algorithm option wins, aliases included.
    legacy = Client.new("ak", "sk", signature_algorithm: "HMAC-SHA1")
    assert legacy.options[:webull_signature_algorithm] == "HMAC-SHA1"

    Application.put_env(
      :ex_webull,
      :config,
      Keyword.put(previous, :signature_algorithm, "HMAC-SHA1")
    )

    try do
      assert Client.signature_algorithm() == "HMAC-SHA1"

      assert Client.new("ak", "sk").options[:webull_signature_algorithm] == "HMAC-SHA1"

      # The per-client option still overrides the app config.
      sha256 = Client.new("ak", "sk", signature_algorithm: :sha256)
      assert sha256.options[:webull_signature_algorithm] == "HMAC-SHA256"
    after
      Application.put_env(:ex_webull, :config, previous)
    end
  end
end
