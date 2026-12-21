defmodule ExWebull.Client do
  @moduledoc """
  HTTP client factory for the Webull OpenAPI.

  Returns a `Req.Request.t()` preconfigured with base URL, JSON content
  type, transient retry, the required `x-version` header, an optional
  access token, and an attached HMAC request signer (HMAC-SHA256 by
  default; see the `:signature_algorithm` option of `new/3`).

  ## Three hosts

  Webull serves the trading and market-data APIs from different hosts,
  and the Broker API (FD / Omni-Sub) from its own family:

      trade  = ExWebull.Client.new("app_key", "app_secret")
      md     = ExWebull.Client.new_market_data("app_key", "app_secret")
      broker = ExWebull.Client.new_broker("app_key", "app_secret")

      {:ok, accounts} = ExWebull.Account.list(trade)
      {:ok, snap} = ExWebull.MarketData.Stock.snapshot(md, "AAPL")
      {:ok, balances} = ExWebull.Broker.balances(broker, account_id: "ACC-1")

  ## Access tokens

  Accounts with Two-Factor Authentication enabled must send an
  `x-access-token` header. Create one with `ExWebull.Token.create/1`,
  verify it in the Webull app, then pass it here:

      client = ExWebull.Client.new(key, secret, access_token: token)

  Without 2FA the header is unnecessary and can be omitted.
  """

  @type client :: Req.Request.t()
  @type response :: {:ok, term()} | {:error, term()}

  @doc """
  Creates a client pointed at the Trading API host.

  ## Options

    - `:access_token` — value for the `x-access-token` header.
    - `:base_url` — override the HTTP base URL (default from app config).
    - `:api_version` — `x-version` header value (default `"v3"`; the API
      still accepts `"v2"`).
    - `:signature_algorithm` — request signing scheme: `"HMAC-SHA256"`
      (default) or `"HMAC-SHA1"` (legacy; aliases such as `:sha256` work
      too). App config `:signature_algorithm` sets the default for every
      client; per-client options win. See `signature_algorithm/0`.
    - `:plug` — inject a `Req.Test` stub.
    - `:receive_timeout` — override receive timeout in ms (default from
      `timeout/0`, i.e. app config).
    - `:max_retries` — override the transient retry count (default `3`).
    - `:retry_delay` — override the backoff function applied between
      retries, `attempt -> delay_ms` (default `500 * 2^attempt` ms).
  """
  @spec new(String.t() | nil, String.t() | nil, keyword()) :: client()
  def new(app_key, app_secret, opts \\ []) do
    headers =
      [
        {"content-type", "application/json"},
        {"x-version", Keyword.get(opts, :api_version, "v3")}
      ]
      |> maybe_token(Keyword.get(opts, :access_token))

    req_opts =
      [
        base_url: Keyword.get(opts, :base_url, base_url()),
        headers: headers,
        retry: :transient,
        max_retries: 3,
        retry_delay: fn attempt -> 500 * Integer.pow(2, attempt) end
      ]
      |> maybe_put(:plug, Keyword.get(opts, :plug))
      |> maybe_put(:receive_timeout, Keyword.get(opts, :receive_timeout, timeout()))
      |> maybe_put(:max_retries, Keyword.get(opts, :max_retries))
      |> maybe_put(:retry_delay, Keyword.get(opts, :retry_delay))

    algorithm = Keyword.get(opts, :signature_algorithm) || signature_algorithm()

    Req.new(req_opts)
    |> ExWebull.Auth.attach(app_key, app_secret, algorithm: algorithm)
  end

  @doc """
  Creates a client pointed at the Market Data API host.

  Accepts the same options as `new/3`; an explicit `:base_url` wins.
  """
  @spec new_market_data(String.t() | nil, String.t() | nil, keyword()) :: client()
  def new_market_data(app_key, app_secret, opts \\ []) do
    new(app_key, app_secret, Keyword.put_new(opts, :base_url, market_data_base_url()))
  end

  @doc """
  Creates a client pointed at the Broker API (FD / Omni-Sub) host.

  Accepts the same options as `new/3`; an explicit `:base_url` wins.
  Defaults to `broker_base_url/0` — production
  `https://broker-api.webull.com`; configure `:broker_base_url` to
  reach the sandbox host `https://broker-api.sandbox.webull.com`.
  """
  @spec new_broker(String.t() | nil, String.t() | nil, keyword()) :: client()
  def new_broker(app_key, app_secret, opts \\ []) do
    new(app_key, app_secret, Keyword.put_new(opts, :base_url, broker_base_url()))
  end

  @doc "Returns the Trading API base URL from application config."
  @spec base_url() :: String.t()
  def base_url, do: config(:base_url, "https://api.webull.com")

  @doc "Returns the Market Data API base URL from application config."
  @spec market_data_base_url() :: String.t()
  def market_data_base_url,
    do: config(:market_data_base_url, "https://broker-api.webull.com")

  @doc """
  Returns the request signing algorithm from application config.

  Defaults to `"HMAC-SHA256"`. Set `"HMAC-SHA1"` to move every client to
  the legacy scheme:

      config :ex_webull, :config, signature_algorithm: "HMAC-SHA1"

  A per-client `:signature_algorithm` option (see `new/3`) wins over this
  default. The value is normalised, so `"hmac-sha1"` or `:sha256` also
  work here.
  """
  @spec signature_algorithm() :: String.t()
  def signature_algorithm do
    config(:signature_algorithm, ExWebull.Auth.default_algorithm())
    |> ExWebull.Auth.normalize_algorithm()
  end

  @doc """
  Returns the Broker API (FD / Omni-Sub) base URL from application
  config; defaults to the production host `https://broker-api.webull.com`.

  The sandbox host is `https://broker-api.sandbox.webull.com`:

      config :ex_webull, :config,
        broker_base_url: "https://broker-api.sandbox.webull.com"
  """
  @spec broker_base_url() :: String.t()
  def broker_base_url, do: config(:broker_base_url, "https://broker-api.webull.com")

  @doc """
  Returns the receive timeout in milliseconds every request uses unless a
  client overrides it with `:receive_timeout`.

  Defaults to 30_000. The client retries transient failures up to 3 times
  with exponential backoff, so a dead endpoint can hold a call for roughly
  `4 × timeout` before failing — lower it when your caller runs under a
  tighter budget:

      config :ex_webull, :config, timeout: 5_000
  """
  @spec timeout() :: non_neg_integer()
  def timeout, do: config(:timeout, 30_000)

  @doc "Returns the MQTT streaming host/port tuple from application config."
  @spec mqtt_endpoint() :: {String.t(), non_neg_integer()}
  def mqtt_endpoint do
    {config(:mqtt_host, "data-api.webull.com"), config(:mqtt_port, 1883)}
  end

  @doc "Returns the trade-events gRPC host/port tuple."
  @spec trade_events_endpoint() :: {String.t(), non_neg_integer()}
  def trade_events_endpoint do
    {config(:trade_events_host, "events-api.webull.com"), config(:trade_events_port, 443)}
  end

  @doc """
  Returns the trade-events SSE subscribe URL.

  Defaults to `"https://events-api.webull.com/subscribe/sse"`; the
  sandbox endpoint is
  `"https://events-api.sandbox.webull.com/subscribe/sse"`.
  """
  @spec trade_events_sse_url() :: String.t()
  def trade_events_sse_url do
    config(:trade_events_sse_url, "https://events-api.webull.com/subscribe/sse")
  end

  @doc """
  Returns the configured trade-events transport.

  `:grpc` (the default) or `:sse`; see `ExWebull.TradeEvents`.
  """
  @spec events_transport() :: :grpc | :sse
  def events_transport, do: config(:events_transport, :grpc)

  @doc """
  Returns the FIX endpoint `{host, port}` from application config.

  Webull supplies the FIX host, port, and credentials when a session is
  activated (see the [FIX FAQ](https://developer.webull.com/apis/docs/fix/faq)),
  so there is no published default. Set them with:

      config :ex_webull, :config, fix_host: "...", fix_port: ...

  or pass `:host` / `:port` to `ExWebull.FIX.Session.start_link/1`.
  """
  @spec fix_endpoint() :: {String.t() | nil, non_neg_integer() | nil}
  def fix_endpoint do
    {config(:fix_host, nil), config(:fix_port, nil)}
  end

  @doc "Returns the default region id (`\"US\"`)."
  @spec region() :: String.t()
  def region, do: config(:region, "US")

  @doc """
  Unwraps a Webull API response into `{:ok, body}` / `{:error, reason}`.

  Successful responses are returned as-is — Webull does not wrap them in
  a universal envelope. Every failure arrives as a tagged tuple with the
  response body exposed:

    - `{:unauthorized, body}` — HTTP 401.
    - `{:forbidden, body}` — HTTP 403; market-data entitlement failures
      carry `%{"error_code" => "MARKET_DATA_NOT_SUBSCRIBED"}`.
    - `{:not_found, body}` — HTTP 404.
    - `{:rate_limited, body}` — HTTP 429.
    - `{:api_error, status, body}` — any other 4xx/5xx.
    - `{:connection_error, reason}` — the request never got an answer.
  """
  @spec handle_response({:ok, Req.Response.t()} | {:error, term()}) :: response()
  def handle_response({:ok, %Req.Response{status: status, body: body}}) when status in 200..299 do
    {:ok, body}
  end

  def handle_response({:ok, %Req.Response{status: 401, body: body}}),
    do: {:error, {:unauthorized, body}}

  def handle_response({:ok, %Req.Response{status: 403, body: body}}),
    do: {:error, {:forbidden, body}}

  def handle_response({:ok, %Req.Response{status: 404, body: body}}),
    do: {:error, {:not_found, body}}

  def handle_response({:ok, %Req.Response{status: 429, body: body}}),
    do: {:error, {:rate_limited, body}}

  def handle_response({:ok, %Req.Response{status: status, body: body}}) when status >= 400 do
    {:error, {:api_error, status, body}}
  end

  def handle_response({:error, reason}), do: {:error, {:connection_error, reason}}

  defp config(key, default) do
    Application.get_env(:ex_webull, :config, []) |> Keyword.get(key, default)
  end

  defp maybe_token(headers, nil), do: headers
  defp maybe_token(headers, token), do: headers ++ [{"x-access-token", token}]

  defp maybe_put(opts, _key, nil), do: opts
  defp maybe_put(opts, key, value), do: Keyword.put(opts, key, value)
end
