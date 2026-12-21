defmodule ExWebull.TradeEvents.SSE.StreamLiveTest do
  @moduledoc """
  Drives the Mint plumbing of `ExWebull.TradeEvents.SSE.Stream`
  against a loopback HTTP/1.1 server: a plain `:gen_tcp` listener
  serves canned `text/event-stream` responses. No external network and
  no new dependencies — the socket never leaves 127.0.0.1.
  """
  use ExUnit.Case, async: true

  alias ExWebull.TradeEvents.SSE.Stream

  # Starts a one-shot SSE server on an ephemeral loopback port and
  # returns the port. The server replies (optionally) with
  # `status`/`content_type`, sends `frames`, optionally keeps the
  # connection open for `hold_ms` before closing it, and reports the
  # raw request it received.
  defp start_server(frames, opts \\ []) do
    parent = self()

    status = Keyword.get(opts, :status, 200)
    content_type = Keyword.get(opts, :content_type, "text/event-stream")
    hold_ms = Keyword.get(opts, :hold_ms, 0)

    pid =
      spawn_link(fn ->
        {:ok, listen} =
          :gen_tcp.listen(0, [:binary, packet: :raw, active: false, ip: {127, 0, 0, 1}])

        {:ok, port} = :inet.port(listen)
        send(parent, {:port, port})

        {:ok, sock} = :gen_tcp.accept(listen)
        send(parent, {:raw_request, read_request(sock, "")})

        head =
          "HTTP/1.1 #{status} OK\r\ncontent-type: #{content_type}\r\n\r\n"

        :gen_tcp.send(sock, head)

        for frame <- frames do
          :gen_tcp.send(sock, frame)
        end

        if hold_ms > 0, do: Process.sleep(hold_ms)
        :gen_tcp.close(sock)
      end)

    assert_receive {:port, port}
    {pid, port}
  end

  # Reads until the end of the request headers; the server never needs
  # the body.
  defp read_request(sock, acc) do
    case :gen_tcp.recv(sock, 0, 1_000) do
      {:ok, data} ->
        combined = acc <> data

        if String.contains?(combined, "\r\n\r\n"),
          do: combined,
          else: read_request(sock, combined)

      {:error, _} ->
        acc
    end
  end

  test "open/3 streams frames from a live SSE response and sends the subscribe request" do
    {_pid, port} =
      start_server([
        "id: 1\r\nevent: message\r\ndata: {\"eventType\":\"SubscribeSuccess\"}\r\n\r\n",
        "data: {\"eventType\":\"Ping\"}\r\n\r\n"
      ])

    {:ok, stream} =
      Stream.open(
        "http://127.0.0.1:#{port}/subscribe/sse",
        [{"accept", "text/event-stream"}, {"content-type", "application/json"}],
        ~s({"subscribeType":1,"timestamp":1,"accounts":["ACC-1"]})
      )

    assert [
             {:ok,
              %{
                id: "1",
                event: "message",
                data: ~s({"eventType":"SubscribeSuccess"})
              }},
             {:ok, %{id: nil, event: nil, data: ~s({"eventType":"Ping"})}}
           ] = Enum.take(stream, 2)

    assert_receive {:raw_request, raw}
    assert raw =~ "POST /subscribe/sse HTTP/1.1"
    assert raw =~ "accept: text/event-stream"
    assert raw =~ ~s({"subscribeType":1)
  end

  test "frames split across TCP segments are reassembled" do
    {_pid, port} =
      start_server([
        "id: 9\r\ndata: {\"ev",
        "entType\":\"Ping\"}\r\n\r\n"
      ])

    {:ok, stream} = Stream.open("http://127.0.0.1:#{port}/", [], "")

    assert [{:ok, %{id: "9", data: ~s({"eventType":"Ping"})}}] = Enum.take(stream, 1)
  end

  test "a server close surfaces a terminal :closed error" do
    {_pid, port} =
      start_server(["data: {\"eventType\":\"Ping\"}\r\n\r\n"], hold_ms: 200)

    {:ok, stream} = Stream.open("http://127.0.0.1:#{port}/", [], "")

    assert [
             {:ok, %{data: ~s({"eventType":"Ping"})}},
             {:error, :closed}
           ] = Enum.to_list(stream)
  end

  test "a non-2xx status is a terminal error" do
    {_pid, port} = start_server([], status: 500)

    {:ok, stream} = Stream.open("http://127.0.0.1:#{port}/", [], "")

    assert [{:error, {:unexpected_status, 500}}] = Enum.to_list(stream)
  end

  test "a wrong content type is a terminal error" do
    {_pid, port} =
      start_server(["data: x\r\n\r\n"], content_type: "text/plain")

    {:ok, stream} = Stream.open("http://127.0.0.1:#{port}/", [], "")

    assert [{:error, {:unexpected_content_type, "text/plain"}}] = Enum.to_list(stream)
  end

  test "open/3 rejects malformed URLs and unreachable hosts" do
    assert {:error, {:invalid_url, "not a url"}} = Stream.open("not a url", [], "")

    assert {:error, _} = Stream.open("https://127.0.0.1:9/", [], "")
  end
end
