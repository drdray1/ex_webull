defmodule ExWebull.TradeEvents.SSE.Stream do
  @moduledoc """
  Mint-backed Server-Sent Events connection for the trade-events
  channel.

  `ExWebull.Client` is built on Req, which always buffers the whole
  response body and has no response-streaming API — an SSE response
  never ends, so Req cannot carry it. This module therefore talks to
  Mint directly; Mint is already a direct dependency (the gRPC channel
  runs on its Mint adapter).

  `open/3` POSTs the subscribe request and returns a lazy `Enumerable`
  of SSE frames. The enumerable must be consumed from the process that
  called `open/3` (Mint delivers socket messages to the process that
  made the connection). Each element is either:

    * `{:ok, frame}` — one complete SSE frame parsed into
      `%{id: binary() | nil, event: binary() | nil, data: binary() | nil}`
    * `{:error, reason}` — the response ended, the connection dropped,
      or the server answered with an unexpected status or content type
      (terminal element; the stream halts after it)

  `ExWebull.Transport.sse_open/3` forwards here so the trade-events
  tests can stub the network (see `test/test_helper.exs`).
  """

  @type frame :: %{
          id: String.t() | nil,
          event: String.t() | nil,
          data: String.t() | nil
        }

  @doc """
  POSTs `body` to `url` with `headers` and opens the SSE frame stream.

  Returns `{:ok, stream}` / `{:error, reason}`.
  """
  @spec open(String.t(), [{String.t(), String.t()}], iodata()) ::
          {:ok, Enumerable.t()} | {:error, term()}
  def open(url, headers, body) do
    with {:ok, uri} <- parse_url(url),
         {:ok, conn} <- connect(uri),
         {:ok, conn, ref} <- request(conn, uri, headers, body) do
      {:ok, frame_stream(conn, ref)}
    end
  end

  @doc """
  Parses one SSE frame block (the text of a single event, blank-line
  terminated) into a `%{id:, event:, data:}` map.

  Lines are `field: value` records; comment lines (starting with `:`)
  are dropped, `data:` lines accumulate joined by newlines, and unknown
  fields (`retry:` and friends) are ignored. A CRLF-terminated block
  parses the same as an LF-terminated one.
  """
  @spec parse_frame(String.t()) :: frame()
  def parse_frame(block) when is_binary(block) do
    block
    |> String.split("\n")
    |> Enum.reduce(%{id: nil, event: nil, data: nil}, &apply_line/2)
  end

  defp apply_line(line, acc) do
    line = String.replace_suffix(line, "\r", "")

    cond do
      line == "" ->
        acc

      # A comment line (`:` or `: heartbeat`) — keeps the connection
      # warm; handled as a heartbeat upstream.
      String.starts_with?(line, ":") ->
        acc

      true ->
        case String.split(line, ":", parts: 2) do
          [name, value] ->
            apply_field(acc, String.downcase(name), String.replace_prefix(value, " ", ""))

          [name] ->
            apply_field(acc, String.downcase(name), "")
        end
    end
  end

  defp apply_field(acc, "data", value) do
    data =
      case acc.data do
        nil -> value
        existing -> existing <> "\n" <> value
      end

    %{acc | data: data}
  end

  defp apply_field(acc, "id", value), do: %{acc | id: value}
  defp apply_field(acc, "event", value), do: %{acc | event: value}

  # `retry:` and unknown fields carry no per-frame meaning here.
  defp apply_field(acc, _field, _value), do: acc

  # ------------------------------------------------------------------------
  # Connection plumbing
  # ------------------------------------------------------------------------

  defp parse_url(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} = uri
      when scheme in ["http", "https"] and is_binary(host) ->
        {:ok,
         %{
           scheme: String.to_existing_atom(scheme),
           host: host,
           port: uri.port || default_port(scheme),
           path: uri.path || "/",
           query: uri.query
         }}

      _ ->
        {:error, {:invalid_url, url}}
    end
  end

  defp default_port("https"), do: 443
  defp default_port("http"), do: 80

  defp connect(uri) do
    opts =
      case uri.scheme do
        # Same TLS verification posture the gRPC channel uses.
        :https ->
          [transport_opts: [verify: :verify_peer, cacerts: :public_key.cacerts_get()]]

        :http ->
          []
      end

    Mint.HTTP.connect(uri.scheme, uri.host, uri.port, opts)
  end

  defp request(conn, uri, headers, body) do
    path =
      case uri.query do
        nil -> uri.path
        query -> uri.path <> "?" <> query
      end

    Mint.HTTP.request(conn, "POST", path, headers, body)
  end

  # The returned enumerable must be reduced from the process that
  # called `open/3`: Mint delivers the connection's socket messages to
  # the process that opened the connection, and nothing reassigns
  # that ownership. `ExWebull.TradeEvents.SSE` follows the rule by
  # opening the stream inside its spawned consumer process.
  defp frame_stream(conn, ref) do
    # The `error: nil` key keeps the state map complete: the map-update
    # writes below only allow existing keys (`%{m | k: v}` on a plain map
    # without `k` raises), and the terminal-error paths read it back.
    Stream.resource(
      fn ->
        %{conn: conn, ref: ref, buffer: "", pending: [], done: false, error: nil}
      end,
      &next/1,
      fn state -> Mint.HTTP.close(state.conn) end
    )
  end

  # Yields one element per call. Per `Stream.resource/3`'s protocol
  # the returned tagged tuple is `{[element], state}` to emit the
  # element, `{[], state}` to keep waiting, and `{:halt, state}` when
  # done. Pending frames parsed from earlier chunks are drained first;
  # once a terminal {:error, _} element has been yielded, the next call
  # halts the stream so the resource cleanup (closing the Mint
  # connection) runs.
  defp next(%{pending: [frame | rest]} = state) do
    {[{:ok, frame}], %{state | pending: rest}}
  end

  defp next(%{done: true} = state), do: {:halt, state}

  # `take/1` yields `{:frame, frame, state}` / `{:error, reason, state}`:
  # the terminal-error branch carries the updated state (with `done: true`)
  # so the next `next/1` call halts the stream — and cleanup closes the
  # current connection — instead of looping on a stale state forever.
  defp next(state) do
    case take(state) do
      {:frame, frame, state} -> {[{:ok, frame}], state}
      {:error, reason, state} -> {[{:error, reason}], state}
    end
  end

  # Socket messages Mint's HTTP parser consumes, delivered by gen_tcp
  # (and the TLS layer) to the process that owns the connection — the
  # same process that drives this Enumerable.
  @wire_tags [
    :tcp,
    :ssl,
    :tcp_closed,
    :ssl_closed,
    :tcp_error,
    :ssl_error,
    :tcp_passive,
    :ssl_passive
  ]

  # The Mint connection is process-less, but its socket delivers
  # messages to the process that opened it. The consumer driving this
  # Enumerable is that very process, so messages are picked up here.
  # Messages that are not socket facts (in tests the harness process
  # shares the mailbox) are pushed to the back and picked up by a
  # later `receive` there — they are never dropped.
  defp take(state) do
    receive do
      message ->
        if wire?(message) do
          after_message(state, message)
        else
          send(self(), message)
          take(state)
        end
    end
  end

  defp wire?(message) do
    is_tuple(message) and tuple_size(message) >= 2 and elem(message, 0) in @wire_tags
  end

  defp after_message(state, message) do
    case Mint.HTTP.stream(state.conn, message) do
      :unknown ->
        take(state)

      {:ok, conn, responses} ->
        drain(responses, %{state | conn: conn})

      {:error, conn, reason, responses} ->
        state = %{state | conn: conn, done: true, error: reason}
        drain(responses, state)
    end
  end

  defp drain([], state), do: finish(state)

  defp drain([response | rest], state) do
    state =
      case handle_event(response, state) do
        {:more, state} -> state
        {:stop, reason, state} -> %{state | done: true, error: reason}
      end

    drain(rest, state)
  end

  defp handle_event({:status, ref, status}, %{ref: ref} = state)
       when status in 200..299,
       do: {:more, state}

  defp handle_event({:status, ref, status}, %{ref: ref} = state) do
    {:stop, {:unexpected_status, status}, state}
  end

  defp handle_event({:headers, ref, headers}, %{ref: ref} = state) do
    case content_type(headers) do
      nil ->
        {:more, state}

      ct ->
        if String.contains?(ct, "text/event-stream") do
          {:more, state}
        else
          {:stop, {:unexpected_content_type, ct}, state}
        end
    end
  end

  defp handle_event({:data, ref, _chunk}, %{ref: ref, done: true} = state) do
    # A terminal error is already surfacing (unexpected status or
    # content type); body chunks after it are irrelevant.
    {:more, state}
  end

  defp handle_event({:data, ref, chunk}, %{ref: ref} = state) do
    {:more, %{state | buffer: state.buffer <> chunk}}
  end

  defp handle_event({:done, ref}, %{ref: ref} = state) do
    {:stop, :closed, state}
  end

  defp handle_event({:error, _ref, reason}, state) do
    {:stop, reason, state}
  end

  # Events for other refs, HTTP/2 PINGs, and anything else are ignored.
  defp handle_event(_other, state), do: {:more, state}

  defp content_type(headers) do
    Enum.find_value(headers, fn {k, v} ->
      if String.downcase(k) == "content-type", do: v
    end)
  end

  # After all events from one message batch are processed: surface newly
  # parsed frames, report a terminal error, or keep waiting. Both surface
  # branches carry the updated state so the caller can halt on it (see
  # `next/1`).
  defp finish(state) do
    state = parse_buffer(state)

    cond do
      state.pending != [] ->
        [frame | rest] = state.pending
        {:frame, frame, %{state | pending: rest}}

      state.done ->
        {:error, state.error, state}

      true ->
        take(state)
    end
  end

  # Splits complete frames (blocks terminated by a blank line) out of the
  # byte buffer; whatever remains incomplete stays buffered.
  defp parse_buffer(%{buffer: ""} = state), do: state

  defp parse_buffer(state) do
    parts = String.split(state.buffer, ~r"\r?\n\r?\n")
    {complete, [rest]} = Enum.split(parts, -1)

    %{
      state
      | buffer: rest,
        pending: state.pending ++ Enum.map(complete, &parse_frame/1)
    }
  end
end
