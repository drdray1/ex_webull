defmodule ExWebull.Auth do
  @moduledoc """
  Req plugin for Webull OpenAPI request signing.

  Automatically generates and attaches authentication headers to each
  request as required by the Webull OpenAPI.

  ## Signature schemes

  Two schemes are supported, selectable through the `:signature_algorithm`
  client option or the app config (see `ExWebull.Client.new/3`):

    - `"HMAC-SHA256"` — the default and the recommended scheme. The body
      hash is uppercase SHA256 and the signature is
      `base64(HMAC-SHA256(...))`.
    - `"HMAC-SHA1"` — the legacy scheme, still accepted by Webull for
      existing integrations. The body hash is uppercase MD5 and the
      signature is `base64(HMAC-SHA1(...))`.

  ## Headers

  Signed requests include these headers:

    - `x-app-key` — app key
    - `x-timestamp` — ISO-8601 UTC timestamp (`YYYY-MM-DDTHH:MM:SSZ`)
    - `x-signature-algorithm` — `HMAC-SHA256` or `HMAC-SHA1`
    - `x-signature-version` — `1.0`
    - `x-signature-nonce` — fresh random string per request
    - `x-signature` — base64-encoded signature

  `x-version` and `x-access-token` are also required by the API but do
  **not** participate in the signature; `ExWebull.Client` sets them.

  ## Signature algorithm

  Both schemes share the same canonical signing string; only the body
  hash and the HMAC digest differ:

  1. Collect sign params: lowercased `x-app-key`, `x-timestamp`,
     `x-signature-version`, `x-signature-algorithm`, `x-signature-nonce`,
     and `host`. Merge in query params (lowercased keys).
  2. Sort keys ascending. Build `str1` from `k=v` pairs joined by `&`
     using the raw (unencoded) string values. If a query-param key
     collides with a sign-header key, the existing value is joined with
     the new via `&`.
  3. If a request body is present, compute `str2` as the uppercase hex
     hash of the raw body — SHA256 under `"HMAC-SHA256"`, MD5 under
     `"HMAC-SHA1"`. Omit `str2` entirely when the body is empty.
  4. Build `str3 = path <> "&" <> str1 <> ("&" <> str2 if body)`.
  5. URL-encode `str3` (RFC 3986 strict — everything except
     `A-Za-z0-9-._~` is percent-encoded, and `/` is also encoded).
  6. `signature = base64(HMAC(app_secret <> "&", encoded_string))` using
     the scheme's digest (SHA256 or SHA1).
  """

  @default_algorithm "HMAC-SHA256"
  @legacy_algorithm "HMAC-SHA1"
  @signature_version "1.0"

  @sign_headers [
    "x-app-key",
    "x-timestamp",
    "x-signature-version",
    "x-signature-algorithm",
    "x-signature-nonce"
  ]

  @doc """
  Attaches HMAC request signing to a Req request.

  ## Options

    - `:algorithm` — the signing scheme: `"HMAC-SHA256"` (default) or
      `"HMAC-SHA1"` (legacy). Aliases like `:sha256` or `"hmac-sha1"`
      are accepted; see `normalize_algorithm/1`.
  """
  @spec attach(Req.Request.t(), String.t() | nil, String.t() | nil, keyword()) :: Req.Request.t()
  def attach(request, app_key, app_secret, opts \\ []) do
    algorithm = normalize_algorithm(Keyword.get(opts, :algorithm, @default_algorithm))

    request
    |> Req.Request.register_options([
      :webull_app_key,
      :webull_app_secret,
      :webull_signature_algorithm
    ])
    |> Req.Request.merge_options(
      webull_app_key: app_key,
      webull_app_secret: app_secret,
      webull_signature_algorithm: algorithm
    )
    |> Req.Request.append_request_steps(webull_auth: &sign_request/1)
  end

  @doc "Returns the default signing algorithm (`\"HMAC-SHA256\"`)."
  @spec default_algorithm() :: String.t()
  def default_algorithm, do: @default_algorithm

  @doc """
  Normalises a signing-algorithm specifier to its canonical
  `"HMAC-SHA256"` or `"HMAC-SHA1"` form.

  Atoms and strings in any case are accepted, with `-`, `_`, or spaces
  as separators, plus the short forms without the `HMAC` prefix
  (`:sha256`, `"SHA1"`, ...). `nil` selects the default
  (see `default_algorithm/0`). Raises `ArgumentError` for anything else.
  """
  @spec normalize_algorithm(String.t() | atom() | nil) :: String.t()
  def normalize_algorithm(nil), do: @default_algorithm

  def normalize_algorithm(algorithm) when is_binary(algorithm) or is_atom(algorithm) do
    case algorithm
         |> to_string()
         |> String.upcase()
         |> String.replace(~r/[^A-Z0-9]/, "") do
      canonical when canonical in ~w(HMACSHA256 SHA256) ->
        "HMAC-SHA256"

      canonical when canonical in ~w(HMACSHA1 SHA1) ->
        "HMAC-SHA1"

      other ->
        raise ArgumentError,
              "unknown signing algorithm #{inspect(other)}, expected one of " <>
                ~s("HMAC-SHA256", "HMAC-SHA1")
    end
  end

  @doc """
  Computes the signature for given request components.

  Exposed for testing and for gRPC/MQTT reuse.

  `sign_params` is a map of lowercased string keys to string values. It
  must already include the sign headers (`x-app-key`, `x-timestamp`,
  `x-signature-version`, `x-signature-algorithm`, `x-signature-nonce`,
  `host`) and any query params. Body should be a JSON-serialized string
  or `nil`.

  The signing scheme is taken from the `x-signature-algorithm` entry of
  `sign_params`, falling back to the legacy `"HMAC-SHA1"` when absent.
  Use `compute_signature/5` to select the scheme explicitly.
  """
  @spec compute_signature(map(), String.t(), String.t() | nil, String.t()) :: String.t()
  def compute_signature(sign_params, uri, body, app_secret) do
    algorithm = Map.get(sign_params, "x-signature-algorithm") || @legacy_algorithm
    compute_signature(sign_params, uri, body, app_secret, algorithm)
  end

  @doc """
  Same as `compute_signature/4`, but takes the signing scheme
  explicitly: `"HMAC-SHA256"` or `"HMAC-SHA1"` (aliases such as `:sha256`
  are accepted, and `nil` selects the default; see
  `normalize_algorithm/1`).
  """
  @spec compute_signature(
          map(),
          String.t(),
          String.t() | nil,
          String.t(),
          String.t() | atom() | nil
        ) :: String.t()
  def compute_signature(sign_params, uri, body, app_secret, algorithm) do
    algorithm = normalize_algorithm(algorithm)
    sign_string = build_sign_string(sign_params, uri, body, algorithm)

    encoded = url_encode(sign_string)

    :crypto.mac(:hmac, hmac_digest(algorithm), app_secret <> "&", encoded)
    |> Base.encode64()
  end

  @doc "Generates an ISO-8601 UTC timestamp string (`YYYY-MM-DDTHH:MM:SSZ`)."
  @spec generate_timestamp() :: String.t()
  def generate_timestamp do
    DateTime.utc_now()
    |> DateTime.truncate(:second)
    |> DateTime.to_iso8601()
  end

  @doc "Generates a UUID-style random nonce (32-hex-char string, no dashes)."
  @spec generate_nonce() :: String.t()
  def generate_nonce do
    :crypto.strong_rand_bytes(16) |> Base.encode16(case: :lower)
  end

  @doc false
  @spec sign_headers() :: [String.t()]
  def sign_headers, do: @sign_headers

  defp sign_request(request) do
    app_key = request.options[:webull_app_key]
    app_secret = request.options[:webull_app_secret]

    if app_key && app_secret do
      do_sign(request, app_key, app_secret)
    else
      request
    end
  end

  defp do_sign(request, app_key, app_secret) do
    algorithm = request.options[:webull_signature_algorithm] || @default_algorithm
    timestamp = generate_timestamp()
    nonce = generate_nonce()
    host = extract_host(request)
    uri = extract_uri(request)
    body = extract_body(request)
    query = extract_query(request)

    sign_params =
      %{
        "x-app-key" => app_key,
        "x-timestamp" => timestamp,
        "x-signature-algorithm" => algorithm,
        "x-signature-version" => @signature_version,
        "x-signature-nonce" => nonce,
        "host" => host
      }
      |> merge_query(query)

    signature = compute_signature(sign_params, uri, body, app_secret, algorithm)

    request
    |> Req.Request.put_header("x-app-key", app_key)
    |> Req.Request.put_header("x-timestamp", timestamp)
    |> Req.Request.put_header("x-signature-algorithm", algorithm)
    |> Req.Request.put_header("x-signature-version", @signature_version)
    |> Req.Request.put_header("x-signature-nonce", nonce)
    |> Req.Request.put_header("x-signature", signature)
  end

  defp build_sign_string(sign_params, uri, body, algorithm) do
    sorted =
      sign_params
      |> Enum.sort_by(fn {k, _v} -> k end)
      |> Enum.map_join("&", fn {k, v} -> "#{k}=#{v}" end)

    base =
      case uri do
        nil -> sorted
        "" -> sorted
        _ -> uri <> "&" <> sorted
      end

    case body_hash(body, algorithm) do
      nil -> base
      hash -> base <> "&" <> hash
    end
  end

  # The body segment is the uppercase hex body hash for the scheme in
  # use: SHA256 for "HMAC-SHA256", MD5 for the legacy "HMAC-SHA1". An
  # empty body omits the segment entirely.
  @spec body_hash(String.t() | nil, String.t()) :: String.t() | nil
  defp body_hash(nil, _algorithm), do: nil
  defp body_hash("", _algorithm), do: nil

  defp body_hash(body, algorithm) when is_binary(body) do
    digest =
      case algorithm do
        "HMAC-SHA1" -> :crypto.hash(:md5, body)
        "HMAC-SHA256" -> :crypto.hash(:sha256, body)
      end

    Base.encode16(digest, case: :upper)
  end

  @spec hmac_digest(String.t()) :: :sha | :sha256
  defp hmac_digest("HMAC-SHA1"), do: :sha
  defp hmac_digest("HMAC-SHA256"), do: :sha256

  @spec url_encode(String.t()) :: String.t()
  defp url_encode(string) do
    URI.encode(string, &unreserved?/1)
  end

  defp unreserved?(c)
       when c in ?A..?Z
       when c in ?a..?z
       when c in ?0..?9
       when c in [?-, ?., ?_, ?~],
       do: true

  defp unreserved?(_), do: false

  defp extract_uri(request) do
    case request.url do
      %URI{path: path} when is_binary(path) -> path
      _ -> ""
    end
  end

  defp extract_host(request) do
    case request.url do
      %URI{host: host} when is_binary(host) -> host
      _ -> ""
    end
  end

  defp extract_query(%{url: %URI{query: nil}}), do: %{}

  defp extract_query(%{url: %URI{query: q}}) when is_binary(q) do
    URI.decode_query(q)
  end

  defp extract_query(_), do: %{}

  defp extract_body(%{body: nil}), do: nil
  defp extract_body(%{body: ""}), do: nil
  defp extract_body(%{body: body}) when is_binary(body), do: body

  # Req encodes JSON into iodata before request steps run, so a `json:`
  # body reaches the signer already serialized.
  defp extract_body(%{body: body}) when is_list(body), do: IO.iodata_to_binary(body)

  # Streamed and enumerable bodies cannot be hashed up front; they sign
  # as if there were no body.
  defp extract_body(_), do: nil

  defp merge_query(sign_params, query) when query == %{}, do: sign_params

  defp merge_query(sign_params, query) do
    Enum.reduce(query, sign_params, fn {k, v}, acc ->
      lk = String.downcase(k)

      case Map.get(acc, lk) do
        nil -> Map.put(acc, lk, to_string(v))
        existing -> Map.put(acc, lk, "#{existing}&#{v}")
      end
    end)
  end
end
