defmodule ExWebull.TradeEvents.SSE.StreamTest do
  @moduledoc """
  Tests the pure SSE wire-format parsing. The Mint connection itself
  needs a live server and is exercised indirectly (via the stubbed
  `ExWebull.Transport.sse_open/3` seam) by the start tests.
  """
  use ExUnit.Case, async: true

  alias ExWebull.TradeEvents.SSE.Stream

  test "parse_frame/1 parses id, event and data lines" do
    block = ~s(id: 42\nevent: message\ndata: {"eventType":"Ping"}\n)

    assert Stream.parse_frame(block) == %{
             id: "42",
             event: "message",
             data: ~s({"eventType":"Ping"})
           }
  end

  test "parse_frame/1 strips a single leading space after the colon" do
    assert Stream.parse_frame("data:  spaced\n").data == " spaced"
  end

  test "parse_frame/1 handles fields without a space after the colon" do
    assert Stream.parse_frame("data:tight\n").data == "tight"
  end

  test "parse_frame/1 joins multi-line data with newlines" do
    assert Stream.parse_frame("data: first\ndata: second\n").data == "first\nsecond"
  end

  test "parse_frame/1 handles CRLF line endings" do
    block = "id: 1\r\nevent: message\r\ndata: {}\r\n"

    assert Stream.parse_frame(block) == %{id: "1", event: "message", data: "{}"}
  end

  test "parse_frame/1 ignores comment lines (heartbeats)" do
    assert Stream.parse_frame(": heartbeat keep-alive\n\n") ==
             %{id: nil, event: nil, data: nil}
  end

  test "parse_frame/1 ignores retry and unknown fields" do
    block = "retry: 1000\nfoo: bar\ndata: x\n"

    assert Stream.parse_frame(block) == %{id: nil, event: nil, data: "x"}
  end

  test "parse_frame/1 leaves absent fields nil" do
    assert Stream.parse_frame("data: only\n") == %{id: nil, event: nil, data: "only"}
  end
end
