defmodule SnappyEx.Raw.Encoder do
  @moduledoc false

  import Bitwise

  @compile {:inline,
            [
              copy_chunk_length: 2,
              encode_copy: 3,
              match_key: 2,
              match_length: 4,
              next_skip: 3,
              remember_match_tail: 4,
              remember_position: 3
            ]}

  @min_match 4
  @max_offset 65_535
  @max_input_size 0xFFFFFFFF
  @initial_skip 32
  @block_bits 16
  @min_table_bits 8
  @max_table_bits 14
  # Odd 26-bit multiplier: its product with a 32-bit key stays a small integer.
  @hash_multiplier 0x278DDE5

  @spec compress(binary) :: binary
  def compress(input) when is_binary(input) do
    size = byte_size(input)
    output = encode_commands(input, size, encode_preamble(size))

    # Appending over-allocates, so copy to avoid retaining the spare capacity.
    :binary.copy(output)
  end

  @doc false
  @spec encode_preamble(non_neg_integer) :: binary
  def encode_preamble(size) when size <= @max_input_size, do: encode_unsigned_varint(size, <<>>)

  def encode_preamble(size) do
    raise ArgumentError, "raw snappy blocks hold at most #{@max_input_size} bytes, got: #{size}"
  end

  defp encode_unsigned_varint(size, output) when size < 0x80, do: <<output::binary, size>>

  defp encode_unsigned_varint(size, output) do
    encode_unsigned_varint(size >>> 7, <<output::binary, 1::1, size::7>>)
  end

  defp encode_commands(input, size, output) when size < @min_match, do: append_literal(output, input, 0, size)

  defp encode_commands(input, size, output) do
    table_bits = table_bits(size, @min_table_bits)
    # Slots hold position + 1, so zero means empty. The table has a fixed size:
    # newer positions overwrite older ones, which bounds memory for any input.
    table = {:atomics.new(1 <<< table_bits, signed: false), 32 - table_bits}

    compress_from(input, size, 0, 0, table, output, @initial_skip)
  end

  defp table_bits(size, bits) when bits < @max_table_bits and 1 <<< bits < size, do: table_bits(size, bits + 1)
  defp table_bits(_size, bits), do: bits

  defp compress_from(input, size, position, anchor, table, output, skip)
       when position + @min_match <= size do
    key = match_key(input, position)
    candidate = remember_position(table, key, position)

    if candidate >= 0 and candidate >= position - @max_offset and match_key(input, candidate) == key do
      emit_match(input, size, position, anchor, table, output, candidate)
    else
      next_position = position + (skip >>> 5)
      compress_from(input, size, next_position, anchor, table, output, next_skip(position, next_position, skip))
    end
  end

  defp compress_from(input, size, _position, anchor, _table, output, _skip) do
    append_literal(output, input, anchor, size - anchor)
  end

  # Step further after each miss, but start over in every 64 KiB block so an
  # incompressible stretch cannot hide compressible data that follows it.
  defp next_skip(position, next_position, skip) when position >>> @block_bits == next_position >>> @block_bits do
    skip + (skip >>> 5)
  end

  defp next_skip(_position, _next_position, _skip), do: @initial_skip

  defp emit_match(input, size, position, anchor, table, output, candidate) do
    match_length = match_length(input, candidate, position, size)
    match_end = position + match_length
    output = output |> append_literal(input, anchor, position - anchor) |> append_copy(position - candidate, match_length)

    if match_length >= 16 do
      remember_match_tail(table, input, size, match_end)
    end

    compress_from(input, size, match_end, match_end, table, output, @initial_skip)
  end

  defp match_key(input, position) do
    <<_::binary-size(^position), key::little-32, _::binary>> = input
    key
  end

  # Returns the previous position stored for the key's hash, or -1.
  defp remember_position({table_ref, hash_shift}, key, position) do
    slot = ((key * @hash_multiplier &&& 0xFFFFFFFF) >>> hash_shift) + 1
    candidate = :atomics.get(table_ref, slot) - 1
    :atomics.put(table_ref, slot, position + 1)
    candidate
  end

  defp match_length(input, candidate, position, size) do
    candidate_at = candidate + @min_match
    position_at = position + @min_match
    remaining = size - position_at

    candidate_tail = binary_part(input, candidate_at, remaining)
    position_tail = binary_part(input, position_at, remaining)

    @min_match + :binary.longest_common_prefix([candidate_tail, position_tail])
  end

  defp remember_match_tail(table, input, size, match_end) when match_end - 1 + @min_match <= size do
    remember_position(table, match_key(input, match_end - 1), match_end - 1)
    :ok
  end

  defp remember_match_tail(_table, _input, _size, _match_end), do: :ok

  defp append_literal(output, _input, _start, 0), do: output

  defp append_literal(output, input, start, length) do
    data = binary_part(input, start, length)
    length_minus_one = length - 1

    cond do
      length_minus_one < 60 -> <<output::binary, length_minus_one::6, 0b00::2, data::binary>>
      length_minus_one <= 0xFF -> <<output::binary, 60::6, 0b00::2, length_minus_one, data::binary>>
      length_minus_one <= 0xFFFF -> <<output::binary, 61::6, 0b00::2, length_minus_one::little-16, data::binary>>
      length_minus_one <= 0xFFFFFF -> <<output::binary, 62::6, 0b00::2, length_minus_one::little-24, data::binary>>
      true -> <<output::binary, 63::6, 0b00::2, length_minus_one::little-32, data::binary>>
    end
  end

  defp append_copy(output, offset, length) when length <= 64, do: encode_copy(output, offset, length)

  defp append_copy(output, offset, length) do
    chunk_length = copy_chunk_length(offset, length)
    output |> encode_copy(offset, chunk_length) |> append_copy(offset, length - chunk_length)
  end

  defp copy_chunk_length(offset, length) when offset < 2048 do
    case rem(length, 64) do
      1 -> 61
      2 -> 62
      3 -> 63
      _remainder -> 64
    end
  end

  defp copy_chunk_length(_offset, _length) do
    64
  end

  defp encode_copy(output, offset, length) when length >= 4 and length <= 11 and offset < 2048 do
    <<output::binary, offset >>> 8::3, length - 4::3, 0b01::2, offset::8>>
  end

  # Matches never reach back further than @max_offset, so two bytes suffice.
  defp encode_copy(output, offset, length) do
    <<output::binary, length - 1::6, 0b10::2, offset::little-16>>
  end
end
