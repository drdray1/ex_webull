defmodule ExWebull.TradeEvents.EventTest do
  use ExUnit.Case, async: true

  alias ExWebull.Proto.Events.SubscribeResponse
  alias ExWebull.TradeEvents.Event

  test "from_proto decodes a JSON payload" do
    resp = %SubscribeResponse{
      eventType: :SubscribeSuccess,
      subscribeType: 1,
      contentType: "application/json",
      payload: ~s({"orderId":"ORD-1","status":"FILLED"}),
      requestId: "REQ-1",
      timestamp: 1_700_000_000
    }

    assert %Event{
             event_type: :SubscribeSuccess,
             content_type: "application/json",
             payload: %{"orderId" => "ORD-1", "status" => "FILLED"},
             request_id: "REQ-1",
             timestamp: 1_700_000_000
           } = Event.from_proto(resp)
  end

  test "from_proto passes non-JSON payloads through raw" do
    resp = %SubscribeResponse{
      eventType: :Ping,
      contentType: "text/plain",
      payload: "ping"
    }

    assert %Event{event_type: :Ping, payload: "ping"} = Event.from_proto(resp)
  end

  test "from_proto handles empty payload gracefully" do
    resp = %SubscribeResponse{eventType: :SubscribeSuccess, contentType: "application/json"}
    assert %Event{payload: ""} = Event.from_proto(resp)
  end

  test "from_proto tolerates invalid JSON by returning the raw string" do
    resp = %SubscribeResponse{
      eventType: :SubscribeSuccess,
      contentType: "application/json",
      payload: "not json {"
    }

    assert %Event{payload: "not json {"} = Event.from_proto(resp)
  end

  test "from_proto decodes a double-encoded 1028 position-event payload" do
    event = %{
      "event_name" => "Number of rate cuts in 2025",
      "settle_result" => "Yes",
      "settle_side" => "Yes",
      "settle_amount" => "40.00"
    }

    # Webull ships this payload JSON-encoded twice: the payload field
    # holds a JSON string that still contains the event JSON.
    resp = %SubscribeResponse{
      eventType: 1028,
      subscribeType: 2,
      contentType: "application/json",
      payload: Jason.encode!(Jason.encode!(event)),
      requestId: "REQ-1",
      timestamp: 1_700_000_000
    }

    assert %Event{
             event_type: 1028,
             subscribe_type: 2,
             payload: ^event,
             request_id: "REQ-1",
             timestamp: 1_700_000_000
           } = Event.from_proto(resp)
  end

  test "from_proto decodes a single-encoded 1028 position-event payload" do
    resp = %SubscribeResponse{
      eventType: 1028,
      subscribeType: 2,
      contentType: "application/json",
      payload: ~s({"event_name":"Number of rate cuts in 2025","settle_result":"Yes"}),
      requestId: "REQ-1",
      timestamp: 1_700_000_000
    }

    assert %Event{
             event_type: 1028,
             payload: %{
               "event_name" => "Number of rate cuts in 2025",
               "settle_result" => "Yes"
             }
           } = Event.from_proto(resp)
  end

  test "from_proto keeps a decoded JSON string that is not itself JSON" do
    resp = %SubscribeResponse{
      eventType: 1028,
      contentType: "application/json",
      payload: ~s("plain text")
    }

    assert %Event{event_type: 1028, payload: "plain text"} = Event.from_proto(resp)
  end
end
