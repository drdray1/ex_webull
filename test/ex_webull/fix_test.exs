defmodule ExWebull.FIXTest do
  use ExUnit.Case, async: true

  alias ExWebull.FIX

  # The session-facing surface (start_link/stop/send_heartbeat) is
  # covered end-to-end with a stubbed transport in
  # ExWebull.FIX.SessionTest; here only the pure codec delegates.

  test "the facade encodes and decodes" do
    {:ok, wire} =
      FIX.encode(
        %{msg_type: "A", username: "user", password: "secret"},
        sender_comp_id: "MYFIRM",
        target_comp_id: "WEBULL",
        seq_num: 1,
        sending_time: "20261221-09:30:00"
      )

    assert {:ok, msg} = FIX.decode(wire)
    assert msg.msg_type == "A"
    assert msg.seq_num == 1
    assert msg.begin_string == "FIX.4.2"
    assert msg.checksum_ok?
    assert {553, "user"} in msg.fields
    assert {554, "secret"} in msg.fields
    assert {49, "MYFIRM"} in msg.fields
    assert {56, "WEBULL"} in msg.fields
  end

  test "the facade surfaces codec errors" do
    assert FIX.encode(%{username: "u"}) == {:error, :missing_msg_type}
    assert FIX.decode("") == {:error, :empty_message}
    assert FIX.decode(42) == {:error, {:invalid_input, 42}}
  end
end
