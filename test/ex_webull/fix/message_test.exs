defmodule ExWebull.FIX.MessageTest do
  use ExUnit.Case, async: true

  alias ExWebull.FIX.Message

  @soh <<1>>

  defp logon_fields do
    %{
      msg_type: "A",
      encrypt_method: "0",
      heartbt_int: "30",
      reset_seq_num_flag: "N",
      username: "user",
      password: "secret"
    }
  end

  defp logon_opts do
    [
      sender_comp_id: "MYFIRM",
      target_comp_id: "WEBULL",
      seq_num: 1,
      sending_time: "20261221-09:30:00"
    ]
  end

  test "encodes a Logon to the standard FIX wire format" do
    {:ok, wire} = Message.encode(logon_fields(), logon_opts())

    # Standard header per the Webull FIX spec: 9 is the second field,
    # 35 the third; every field is SOH-separated.
    segments = String.split(wire, @soh)
    assert hd(segments) == "8=FIX.4.2"
    assert Enum.at(segments, 1) =~ ~r/^9=\d+$/
    assert Enum.at(segments, 2) == "34=1"
    assert Enum.at(segments, 3) == "35=A"
    assert {49, "MYFIRM"} in msg_fields(wire)
    assert {52, "20261221-09:30:00"} in msg_fields(wire)
    assert {56, "WEBULL"} in msg_fields(wire)
    assert {98, "0"} in msg_fields(wire)
    assert {108, "30"} in msg_fields(wire)
    assert {141, "N"} in msg_fields(wire)
    assert {553, "user"} in msg_fields(wire)
    assert {554, "secret"} in msg_fields(wire)

    # The trailer carries the checksum; the checksum occupies the last
    # three bytes, so the message has no trailing delimiter.
    refute String.ends_with?(wire, @soh)
    assert List.last(segments) =~ ~r/^10=\d{3}$/
  end

  test "the checksum covers every byte before the trailer" do
    {:ok, wire} =
      Message.encode(%{msg_type: "0"},
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 7,
        sending_time: "20261221-09:30:00"
      )

    ["10=" <> received] = [List.last(String.split(wire, @soh))]

    covered = wire |> String.split("10=", parts: 2) |> hd()
    expected = covered |> :binary.bin_to_list() |> Enum.sum() |> rem(256)

    assert String.to_integer(received) == expected
  end

  test "BodyLength counts the message body" do
    {:ok, wire} =
      Message.encode(%{9999 => "x", msg_type: "0"},
        sender_comp_id: "ABC",
        target_comp_id: "DEFGH",
        seq_num: 12,
        sending_time: "20261221-09:30:00"
      )

    segments = String.split(wire, @soh)
    ["9=" <> bl] = [Enum.find(segments, &String.starts_with?(&1, "9="))]
    body_length = String.to_integer(bl)

    # Everything from the first field after 9 up to and including the
    # SOH before 10=.
    expected =
      segments
      |> Enum.slice(2..-2//1)
      |> Enum.reduce(0, fn segment, acc -> acc + byte_size(segment) + 1 end)

    assert body_length == expected

    {:ok, msg} = Message.decode(wire)
    assert msg.body_length == body_length
    assert msg.checksum_ok?
  end

  test "round-trips unknown tags and emits fields in standard order" do
    # Input order is deliberately scrambled; the encoder must place the
    # standard header first and sort the remaining tags numerically.
    fields = [{:msg_type, "0"}, {9999, "x"}, {55, "AAPL"}, {54, "1"}]

    {:ok, wire} =
      Message.encode(fields,
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 3,
        sending_time: "20261221-09:30:00"
      )

    {:ok, msg} = Message.decode(wire)

    assert msg.checksum_ok?
    assert msg.msg_type == "0"
    assert msg.seq_num == 3

    body_length = msg.fields |> Enum.find(fn {t, _} -> t == 9 end) |> elem(1)
    checksum = msg.fields |> Enum.find(fn {t, _} -> t == 10 end) |> elem(1)

    assert msg.fields == [
             {8, "FIX.4.2"},
             {9, body_length},
             {34, "3"},
             {35, "0"},
             {49, "A"},
             {52, "20261221-09:30:00"},
             {56, "B"},
             {54, "1"},
             {55, "AAPL"},
             {9999, "x"},
             {10, checksum}
           ]
  end

  test "decoding tolerates a trailing delimiter and unknown tags" do
    {:ok, wire} =
      Message.encode(%{12_345 => "vendor", msg_type: "0"},
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 1,
        sending_time: "20261221-09:30:00"
      )

    # Some stacks append a delimiter after the checksum.
    assert {:ok, msg} = Message.decode(wire <> @soh)
    assert msg.msg_type == "0"
    assert msg.checksum_ok?
    assert {12_345, "vendor"} in msg.fields
  end

  test "keeps a non-numeric BodyLength and MsgSeqNum as raw strings" do
    {:ok, wire} =
      Message.encode(%{msg_type: "0"},
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 1,
        sending_time: "20261221-09:30:00"
      )

    # A corrupted or desynced stream may carry a malformed 9 or 34;
    # decoding must not fail but preserve the raw values. Recompute
    # the checksum over the corrupted body so checksum_ok? holds too.
    corrupted =
      wire
      |> String.replace(~r/9=\d+/, "9=12x")
      |> String.replace("34=1", "34=1x5")
      |> String.replace(~r/10=\d{3}$/, "")

    checksum =
      corrupted
      |> :binary.bin_to_list()
      |> Enum.sum()
      |> rem(256)
      |> Integer.to_string()
      |> String.pad_leading(3, "0")

    assert {:ok, msg} = Message.decode(corrupted <> "10=" <> checksum)
    assert msg.msg_type == "0"
    assert msg.checksum_ok?
    assert msg.body_length == "12x"
    assert msg.seq_num == "1x5"
  end

  test "fills header defaults and stringifies values" do
    {:ok, wire} = Message.encode(%{108 => 30, msg_type: "0"})
    {:ok, msg} = Message.decode(wire)

    assert msg.begin_string == "FIX.4.2"
    assert msg.seq_num == 1
    assert msg.checksum_ok?
    assert {49, ""} in msg.fields
    assert {56, ""} in msg.fields
    assert {108, "30"} in msg.fields

    {52, sending_time} = Enum.find(msg.fields, fn {t, _} -> t == 52 end)
    assert sending_time =~ ~r/^\d{8}-\d{2}:\d{2}:\d{2}$/
  end

  test "accepts numeric-string tag keys" do
    {:ok, wire} =
      Message.encode(%{"35" => "0", "553" => "u"},
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 2
      )

    {:ok, msg} = Message.decode(wire)
    assert msg.msg_type == "0"
    assert msg.seq_num == 2
    assert {553, "u"} in msg.fields
  end

  test "flags a bad checksum without failing the decode" do
    {:ok, wire} =
      Message.encode(%{msg_type: "0"},
        sender_comp_id: "A",
        target_comp_id: "B",
        seq_num: 1,
        sending_time: "20261221-09:30:00"
      )

    ["10=" <> received] = [List.last(String.split(wire, @soh))]
    wrong = if received == "000", do: "001", else: "000"
    corrupted = String.replace(wire, ~r/10=\d{3}$/, "10=" <> wrong)

    assert {:ok, msg} = Message.decode(corrupted)
    assert msg.msg_type == "0"
    refute msg.checksum_ok?
  end

  test "decode rejects structural problems" do
    assert Message.decode("") == {:error, :empty_message}
    assert Message.decode(:nope) == {:error, {:invalid_input, :nope}}
    assert Message.decode("garbage") == {:error, {:invalid_field, "garbage"}}

    assert Message.decode("8=FIX.4.2" <> @soh <> @soh <> "35=0") ==
             {:error, :empty_field}

    assert Message.decode("8=FIX.4.2" <> @soh <> "35X=0") ==
             {:error, {:invalid_field, "35X=0"}}
  end

  test "encode rejects bad fields" do
    assert Message.encode(%{username: "u"}) == {:error, :missing_msg_type}

    assert Message.encode(%{msg_type: "0", nope: "x"}) ==
             {:error, {:unknown_tag_name, :nope}}

    assert Message.encode(%{"abc" => "x"}) == {:error, {:invalid_tag, "abc"}}
  end

  defp msg_fields(wire) do
    {:ok, msg} = Message.decode(wire)
    msg.fields
  end
end
