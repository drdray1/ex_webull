defmodule ExWebull.FIX do
  @moduledoc """
  Webull FIX protocol support — session layer.

  This is the first increment of FIX support for ex_webull: it speaks
  to the Webull FIX endpoint described by the
  [Webull Public FIX Interface](https://developer.webull.com/apis/docs/fix/fix-spec)
  (v1.9, based on **FIX 4.2**). It covers the session layer only:
  connectivity, message framing, sequencing, heartbeats, and logon /
  logout. The application layer (NewOrderSingle, ExecutionReport,
  market data) and gap fill / message recovery are deliberate
  follow-ups — see "Out of scope" below.

  ## Wire format

  A FIX message is a sequence of `tag=value` fields separated by SOH
  (`0x01`), per the [About FIX](https://developer.webull.com/apis/docs/fix/about-fix)
  page: a Header (routing and identification), a Body (business data),
  and a Trailer (checksum).

      8=FIX.4.2 SOH 9=<body length> SOH 34=<seq> SOH 35=A SOH ... SOH 10=<checksum>

  The standard header uses tags 8 (BeginString), 9 (BodyLength), 34
  (MsgSeqNum), 35 (MsgType), 49 (SenderCompID), 52 (SendingTime), and
  56 (TargetCompID); the trailer is tag 10 (CheckSum) — the sum of all
  preceding bytes modulo 256, zero-padded to three digits, occupying
  the last three bytes of the message. SOH is written `\\x01` below.

  ## Supported session messages (Webull FIX profile)

  | MsgType | Message | Notes |
  | --- | --- | --- |
  | `A` | Logon | sent on connect; tags 98=0 (no encryption), 108=30 (HeartBtInt), 141=N (ResetSeqNumFlag), 553/554 (Username/Password) |
  | `0` | Heartbeat | sent every `:heartbeat_interval` ms; a heartbeat carrying 112 (TestReqID) answers a TestRequest |
  | `1` | TestRequest | answered with a Heartbeat echoing 112 |
  | `2` | ResendRequest | received and logged; gap fill is a follow-up |
  | `3` | Reject | received and logged |
  | `4` | SequenceReset | 36 (NewSeqNo) moves the receive counter; GapFillFlag=Y is logged, gap fill is a follow-up |
  | `5` | Logout | sent on `stop/1` and answered to a peer Logout, then the session closes |

  Note there is no separate TestResponse message in this profile: the
  Webull spec uses tag 2 for ResendRequest, and a TestRequest is
  answered by a Heartbeat carrying the same TestReqID (112).

  Session setup follows the Webull FIX spec: sequence numbers persist
  across sessions (ResetSeqNumFlag=N, resume from `:next_out_seq`),
  HeartBtInt is fixed at 30 seconds, and Username/Password are always
  required. Host, port, and comp IDs are provided by Webull at
  activation — configure them via `ExWebull.Client.fix_endpoint/0`
  config or `start_link/1` options. Plain TCP and TLS are both
  supported (`:tls` option); which one a session uses is decided
  during onboarding.

  ## Usage

      {:ok, fix} =
        ExWebull.FIX.start_link(
          host: "fix.example.test",
          port: 8080,
          sender_comp_id: "MYFIRM",
          target_comp_id: "WEBULL",
          username: "user",
          password: "secret",
          subscribers: [self()]
        )

      ExWebull.FIX.send_heartbeat(fix)
      ExWebull.FIX.stop(fix)

  Encoding and decoding are pure and socket-free:

      {:ok, wire} =
        ExWebull.FIX.encode(%{msg_type: "A", username: "user", password: "secret"},
          sender_comp_id: "MYFIRM",
          target_comp_id: "WEBULL",
          seq_num: 1
        )

      {:ok, msg} = ExWebull.FIX.decode(wire)
      msg.msg_type    # => "A"
      msg.seq_num     # => 1
      msg.checksum_ok? # => true

  ## Out of scope (follow-ups)

    - **Application layer** — NewOrderSingle (D), OrderCancelRequest
      (F), OrderCancelReplaceRequest (G), ExecutionReport (8),
      CancelReplaceReject (9), and market data requests are not built
      here. The session fans such inbound messages out to subscribers
      as `{:webull_fix_message, decoded}`; outbound application
      messages can ride the same encoding once modelled.
    - **Gap fill / message recovery** — a sequence gap is logged and
      the counter jumps; sending ResendRequests and replaying from the
      message store is a follow-up.
    - **Reconnection** — a dropped connection stops the session;
      supervision and resuming sequence numbers is left to the caller.
  """

  alias ExWebull.FIX.Message
  alias ExWebull.FIX.Session

  @doc """
  Starts a FIX session — see `ExWebull.FIX.Session.start_link/1`.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: Session.start_link(opts)

  @doc """
  Sends a Heartbeat — see `ExWebull.FIX.Session.send_heartbeat/2`.
  """
  @spec send_heartbeat(Session.t(), String.t() | nil) :: :ok | {:error, term()}
  def send_heartbeat(server, test_req_id \\ nil),
    do: Session.send_heartbeat(server, test_req_id)

  @doc """
  Stops the session — see `ExWebull.FIX.Session.stop/1`.
  """
  @spec stop(Session.t()) :: :ok
  def stop(server), do: Session.stop(server)

  @doc """
  Encodes a FIX message — see `ExWebull.FIX.Message.encode/2`.
  """
  @spec encode(map() | Enumerable.t(), keyword()) :: {:ok, binary()} | {:error, term()}
  def encode(fields, opts \\ []), do: Message.encode(fields, opts)

  @doc """
  Decodes a FIX message — see `ExWebull.FIX.Message.decode/1`.
  """
  @spec decode(binary()) :: {:ok, map()} | {:error, term()}
  def decode(wire), do: Message.decode(wire)
end
