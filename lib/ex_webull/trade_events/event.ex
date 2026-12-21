defmodule ExWebull.TradeEvents.Event do
  @moduledoc """
  Normalized trade-event structs delivered to subscribers.

  The underlying gRPC server streams `SubscribeResponse` messages whose
  `payload` is an opaque content-typed string (usually JSON). This
  module converts that into a tagged Elixir struct for ergonomics.

  Connection-level frames carry the proto `eventType` enum (`0`-`4`:
  `:SubscribeSuccess`, `:Ping`, `:AuthError`, `:NumOfConnExceed`,
  `:SubscribeExpired`); business frames carry event codes outside that
  enum — `1024` order events, `1028` position events, `1032` option
  events — which protobuf-elixir keeps as raw integers. Some business
  payloads ship double-JSON-encoded (the `payload` field holds a JSON
  string that itself contains the event JSON); `from_proto/1` decodes
  those a second time.
  """

  alias ExWebull.Proto.Events.SubscribeResponse

  defstruct [
    :event_type,
    :subscribe_type,
    :content_type,
    :payload,
    :request_id,
    :timestamp
  ]

  @type t :: %__MODULE__{
          # Proto enum names for connection-level frames, raw integers
          # for business event codes (1024 order, 1028 position,
          # 1032 option, and anything the server adds later).
          event_type:
            :SubscribeSuccess
            | :Ping
            | :AuthError
            | :NumOfConnExceed
            | :SubscribeExpired
            | non_neg_integer(),
          subscribe_type: non_neg_integer(),
          content_type: String.t(),
          payload: term(),
          request_id: String.t(),
          timestamp: integer()
        }

  @doc """
  Converts a gRPC `SubscribeResponse` into an `%Event{}`.

  If `contentType` is `"application/json"`, the payload is decoded to
  an Elixir term via `Jason`. Webull ships some business events — e.g.
  `eventType: 1028` position events — with the payload as an
  additional JSON-encoded string inside the event JSON, so when the
  first decode yields a string that is itself decodable JSON, it is
  decoded a second time. Other content types (and payloads that are
  not JSON) pass through raw.
  """
  @spec from_proto(SubscribeResponse.t()) :: t()
  def from_proto(%SubscribeResponse{} = r) do
    %__MODULE__{
      event_type: r.eventType,
      subscribe_type: r.subscribeType,
      content_type: r.contentType,
      payload: decode_payload(r.contentType, r.payload),
      request_id: r.requestId,
      timestamp: r.timestamp
    }
  end

  defp decode_payload("application/json", payload) when is_binary(payload) and payload != "" do
    payload |> decode_json() |> decode_json_if_binary()
  end

  defp decode_payload(_content_type, payload), do: payload

  defp decode_json(payload) do
    case Jason.decode(payload) do
      {:ok, term} -> term
      {:error, _} -> payload
    end
  end

  # Double-encoded payloads: the first decode produced a JSON string
  # that still has to be decoded once more to reach the event object.
  defp decode_json_if_binary(json) when is_binary(json) do
    case Jason.decode(json) do
      {:ok, term} -> term
      {:error, _} -> json
    end
  end

  defp decode_json_if_binary(term), do: term
end
