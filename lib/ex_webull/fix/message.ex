defmodule ExWebull.FIX.Message do
  @moduledoc """
  Pure FIX message encoding and decoding for the Webull FIX session
  layer — no socket involved.

  See `ExWebull.FIX` for the wire format, the supported session message
  types, and what is deliberately out of scope.

  ## Encoding

  `encode/2` takes fields as a map or a list of `{tag, value}` pairs
  where the tag is an integer, a numeric string, or one of the known
  atom shorthands (`:msg_type`, `:sender_comp_id`, `:username`, ...).
  Values are stringified with `to_string/1`.

  Fields are emitted in standard FIX order: `8` (BeginString) and
  computed `9` (BodyLength) first, then the standard header tags in
  their canonical order (34, 35, 43, 49, 50, 52, 56, 115, 122, 128),
  then every other tag in ascending numeric order. Because a map has
  no stable order, prefer a list when a message repeats a tag (a
  repeating group — an application-layer concern, see `ExWebull.FIX`).

  The result is the complete message on the wire: SOH (`0x01`)
  separated `tag=value` fields ending with the three-byte `10`
  checksum and **no trailing delimiter** (the checksum occupies the
  last three bytes of a FIX message by definition).

  ## Decoding

  `decode/1` parses one message binary back into a map. Field order,
  out-of-order fields, and unknown tags are all preserved verbatim in
  the `:fields` list. A trailing SOH/CR/LF (some stacks append one) is
  tolerated. The `10` checksum is recomputed and reported through
  `:checksum_ok?` rather than rejected, so a desynced stream stays
  observable; `ExWebull.FIX.Session` logs when it is `false`.

  Decoding is deliberately forgiving: only structurally broken
  segments (empty segments, missing `=`, non-numeric tags, empty
  input) are errors.
  """

  @soh <<1>>

  # Canonical order of the standard header per the Webull FIX spec:
  # tag 9 must be the second field and tag 35 the third. Tag 8 and 9
  # are emitted/computed first by `assemble/1`; the rest follow here.
  @header_tags [34, 35, 43, 49, 50, 52, 56, 115, 122, 128]

  # Atom shorthands for the tags this library cares about.
  @tag_names %{
    begin_string: 8,
    body_length: 9,
    check_sum: 10,
    seq_num: 34,
    msg_type: 35,
    poss_dup_flag: 43,
    sender_comp_id: 49,
    sender_sub_id: 50,
    sending_time: 52,
    target_comp_id: 56,
    on_behalf_of_comp_id: 115,
    orig_sending_time: 122,
    deliver_to_comp_id: 128,
    test_req_id: 112,
    begin_seq_no: 7,
    end_seq_no: 16,
    ref_seq_num: 45,
    new_seq_no: 36,
    gap_fill_flag: 123,
    text: 58,
    encrypt_method: 98,
    heartbt_int: 108,
    reset_seq_num_flag: 141,
    username: 553,
    password: 554,
    symbol: 55,
    side: 54,
    cl_ord_id: 11
  }

  @type field :: {integer(), String.t()}

  @doc """
  Encodes `fields` into a FIX wire message.

  ## Options

    - `:begin_string` — tag 8, defaults to `"FIX.4.2"` (the version
      the Webull FIX interface is based on).
    - `:sender_comp_id` / `:target_comp_id` — tags 49/56, used when
      the fields do not carry them (default: empty).
    - `:seq_num` — tag 34, used when the fields do not carry it
      (default: 1).
    - `:sending_time` — tag 52, used when the fields do not carry it
      (default: now, UTC, `YYYYMMDD-HH:MM:SS`).

  `9` (BodyLength) and `10` (CheckSum) are always computed and
  override anything supplied. Returns `{:error, :missing_msg_type}`
  when neither the fields nor the options provide tag 35.
  """
  @spec encode(map() | Enumerable.t() | [{atom() | integer() | String.t(), term()}], keyword()) ::
          {:ok, binary()} | {:error, term()}
  def encode(fields, opts \\ []) do
    with {:ok, pairs} <- normalize(fields),
         {:ok, pairs} <- fill_headers(pairs, opts) do
      {:ok, assemble(pairs)}
    end
  end

  @doc """
  Decodes one FIX wire message.

  Returns `{:ok, message}` where `message` is a map with:

    - `:begin_string` — tag 8 value or `nil`
    - `:body_length` — tag 9 value as integer (or raw string/`nil`)
    - `:msg_type` — tag 35 value or `nil`
    - `:seq_num` — tag 34 value as integer (or raw string/`nil`)
    - `:checksum` — tag 10 value as received, or `nil`
    - `:checksum_ok?` — `true` only when a `10` field is present and
      its value matches the recomputed checksum
    - `:fields` — every field as `{tag, value}` with integer tags,
      in wire order, duplicates and unknown tags preserved

  Returns `{:error, :empty_message}`, `{:error, :empty_field}`, or
  `{:error, {:invalid_field, segment}}` for structural problems.
  """
  @spec decode(binary()) :: {:ok, map()} | {:error, term()}
  def decode(wire) when is_binary(wire) do
    # Tolerate the delimiter bytes some stacks append after the
    # checksum (a stray SOH, CRLF, or both).
    trimmed = strip_trailing_delimiters(wire)

    if trimmed == "" do
      {:error, :empty_message}
    else
      trimmed
      |> String.split(@soh)
      |> parse_segments()
    end
  end

  def decode(other), do: {:error, {:invalid_input, other}}

  # Strips trailing delimiter bytes repeatedly, so a plain stray SOH, a
  # trailing CRLF, and SOH+CRLF (or the reverse) endings all reduce to
  # the bare message. Note this is deliberately not
  # String.trim_trailing/2: that only removes an exact trailing copy of
  # its second argument, not any of its characters.
  defp strip_trailing_delimiters(<<>> = wire), do: wire

  defp strip_trailing_delimiters(wire) do
    cond do
      String.ends_with?(wire, <<1, 13, 10>>) ->
        strip_trailing_delimiters(binary_part(wire, 0, byte_size(wire) - 3))

      String.ends_with?(wire, <<13, 10>>) ->
        strip_trailing_delimiters(binary_part(wire, 0, byte_size(wire) - 2))

      String.ends_with?(wire, <<1>>) ->
        strip_trailing_delimiters(binary_part(wire, 0, byte_size(wire) - 1))

      true ->
        wire
    end
  end

  # ------------------------------------------------------------------
  # Encoding
  # ------------------------------------------------------------------

  defp normalize(fields) when is_map(fields), do: do_normalize(Map.to_list(fields))
  defp normalize(fields), do: do_normalize(fields)

  defp do_normalize(pairs) do
    Enum.reduce_while(pairs, {:ok, []}, fn {tag, value}, {:ok, acc} ->
      case normalize_pair(tag, value) do
        {:ok, pair} -> {:cont, {:ok, [pair | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, list} -> {:ok, Enum.reverse(list)}
      error -> error
    end
  end

  defp normalize_pair(tag, value) when is_integer(tag), do: {:ok, {tag, to_value(value)}}

  defp normalize_pair(tag, value) when is_binary(tag) or is_list(tag) do
    case Integer.parse(String.trim(to_string(tag))) do
      {n, ""} -> {:ok, {n, to_value(value)}}
      _ -> {:error, {:invalid_tag, tag}}
    end
  end

  defp normalize_pair(tag, value) when is_atom(tag) do
    case Map.fetch(@tag_names, tag) do
      {:ok, n} -> {:ok, {n, to_value(value)}}
      :error -> {:error, {:unknown_tag_name, tag}}
    end
  end

  defp normalize_pair(tag, _value), do: {:error, {:invalid_tag, tag}}

  defp to_value(value) when is_binary(value), do: value
  defp to_value(value), do: to_string(value)

  # Fills the standard header fields the caller did not provide and
  # rejects a message without a MsgType.
  defp fill_headers(pairs, opts) do
    defaults = [
      {8, Keyword.get(opts, :begin_string, "FIX.4.2")},
      {34, Keyword.get(opts, :seq_num, 1)},
      {49, Keyword.get(opts, :sender_comp_id, "")},
      {52, Keyword.get(opts, :sending_time) || utc_now()},
      {56, Keyword.get(opts, :target_comp_id, "")}
    ]

    pairs =
      Enum.reduce(defaults, pairs, fn {tag, default}, acc ->
        if Enum.any?(acc, &match?({^tag, _}, &1)),
          do: acc,
          else: acc ++ [{tag, to_value(default)}]
      end)

    if Enum.any?(pairs, &match?({35, _}, &1)) do
      {:ok, pairs}
    else
      {:error, :missing_msg_type}
    end
  end

  defp assemble(pairs) do
    begin_string = find_value(pairs, 8)

    # Everything except 8, 9 and 10 forms the message body that
    # BodyLength counts and the checksum covers.
    body_pairs =
      pairs
      |> Enum.reject(fn {tag, _value} -> tag in [8, 9, 10] end)
      |> Enum.sort_by(&header_rank/1)

    body =
      Enum.map_join(body_pairs, fn {tag, value} -> "#{tag}=#{value}#{@soh}" end)

    payload = "8=#{begin_string}#{@soh}9=#{byte_size(body)}#{@soh}" <> body
    payload <> "10=#{format_checksum(sum_bytes(payload))}"
  end

  # Standard header tags keep their canonical relative order; every
  # other tag follows in ascending numeric order.
  defp header_rank({tag, _value}) do
    case Enum.find_index(@header_tags, &(&1 == tag)) do
      nil -> {1, tag}
      index -> {0, index}
    end
  end

  defp find_value(pairs, tag) do
    Enum.find_value(pairs, fn {t, v} -> if t == tag, do: v end)
  end

  # Sums via an explicit byte list: at runtime in this stack the
  # Enumerable protocol has no BitString implementation, so
  # Enum.reduce/3 on a binary raises Protocol.UndefinedError.
  defp sum_bytes(binary), do: binary |> :binary.bin_to_list() |> Enum.sum()

  defp format_checksum(sum),
    do: sum |> rem(256) |> Integer.to_string() |> String.pad_leading(3, "0")

  defp utc_now do
    DateTime.utc_now() |> Calendar.strftime("%Y%m%d-%H:%M:%S")
  end

  # ------------------------------------------------------------------
  # Decoding
  # ------------------------------------------------------------------

  defp parse_segments(segments) do
    Enum.reduce_while(segments, {:ok, []}, fn segment, {:ok, acc} ->
      case parse_segment(segment) do
        {:ok, pair} -> {:cont, {:ok, [pair | acc]}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, list} -> build_message(Enum.reverse(list))
      error -> error
    end
  end

  defp parse_segment(""), do: {:error, :empty_field}

  defp parse_segment(segment) do
    case String.split(segment, "=", parts: 2) do
      [tag_string, value] ->
        case Integer.parse(String.trim(tag_string)) do
          {tag, ""} -> {:ok, {tag, value}}
          _ -> {:error, {:invalid_field, segment}}
        end

      [_] ->
        {:error, {:invalid_field, segment}}
    end
  end

  defp build_message(fields) do
    checksum_index = Enum.find_index(fields, &match?({10, _}, &1))

    checksum_ok? =
      case checksum_index do
        nil ->
          false

        index ->
          covered =
            fields
            |> Enum.take(index)
            |> Enum.map_join(fn {tag, value} -> "#{tag}=#{value}#{@soh}" end)

          case Integer.parse(find_value(fields, 10) || "") do
            {received, ""} -> received == rem(sum_bytes(covered), 256)
            :error -> false
          end
      end

    {:ok,
     %{
       begin_string: find_value(fields, 8),
       body_length: loose_integer(find_value(fields, 9)),
       msg_type: find_value(fields, 35),
       seq_num: loose_integer(find_value(fields, 34)),
       checksum: find_value(fields, 10),
       checksum_ok?: checksum_ok?,
       fields: fields
     }}
  end

  defp loose_integer(nil), do: nil

  defp loose_integer(value) do
    case Integer.parse(value) do
      {n, ""} -> n
      _ -> value
    end
  end
end
