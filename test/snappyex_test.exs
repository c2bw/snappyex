defmodule SnappyExTest do
  use ExUnit.Case
  doctest SnappyEx

  @fixture_expectations [
    {"testdata/alice29.txt", 152_089, 87_670, "6b0e6fabc9013c3421db897271c25e81beff44a507f6d885529a70a7d6cb6d54"},
    {"testdata/html", 102_400, 22_469, "e29a984bd6610e2dd5df61b83453c9a5bb2cd460235e9a9e576e1f0e517a6c2e"},
    {"testdata/urls.10K", 712_086, 314_884, "242be44200197506a64a3eb6c959e74c13007587b7d03f59f67538d8e31de3d4"}
  ]

  defp assert_compresses_to(input, expected) do
    assert SnappyEx.compress(input) == expected
    assert SnappyEx.decompress(expected) == {:ok, input}
    assert SnappyEx.decompress!(expected) == input
  end

  defp assert_roundtrips(input) do
    compressed = SnappyEx.compress(input)

    assert SnappyEx.decompress(compressed) == {:ok, input}
    assert SnappyEx.decompress!(compressed) == input

    compressed
  end

  defp assert_framed_roundtrips(input) do
    compressed = SnappyEx.compress_framed(input)

    assert SnappyEx.decompress_framed(compressed) == {:ok, input}
    assert SnappyEx.decompress_framed!(compressed) == input

    compressed
  end

  test "compresses and decompresses raw snappy blocks" do
    input = "banana bandana banana bandana"
    compressed = SnappyEx.compress(input)

    assert compressed != input
    assert SnappyEx.decompress(compressed) == {:ok, input}
    assert SnappyEx.decompress!(compressed) == input
  end

  test "roundtrips arbitrary byte binaries" do
    input = <<0, 1, 2, 255, 128, 0, 64, 250, 7, 8, 9>> <> :binary.copy(<<1, 2, 3, 4>>, 8)

    assert SnappyEx.decompress(SnappyEx.compress(input)) == {:ok, input}
  end

  test "compresses empty input to an empty raw snappy block" do
    assert_compresses_to("", <<0>>)
  end

  test "rejects raw input sizes that do not fit the uint32 preamble" do
    # Checked by size alone: a real 4 GiB input is too large for the test suite.
    assert SnappyEx.Raw.Encoder.encode_preamble(0xFFFFFFFF) == <<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>

    assert_raise ArgumentError, ~r/4294967295 bytes/, fn ->
      SnappyEx.Raw.Encoder.encode_preamble(0x1_0000_0000)
    end
  end

  test "compresses short literal input to the expected raw snappy bytes" do
    assert_compresses_to("abc", <<3, 8, "abc">>)
  end

  test "compresses the largest short literal input to the expected raw snappy bytes" do
    input = for byte <- 0..59, into: <<>>, do: <<byte>>

    assert_compresses_to(input, <<60, 236, input::binary>>)
  end

  test "compresses varint preamble and extended literal length bytes" do
    input = for byte <- 0..129, into: <<>>, do: <<byte>>

    assert_compresses_to(input, <<0x82, 0x01, 0xF0, 0x81, input::binary>>)
  end

  test "compresses repeated input to literal and copy commands" do
    assert_compresses_to("abcabcabc", <<9, 8, "abc", 9, 3>>)
  end

  test "splits long copies into snappy-sized copy chunks" do
    input = :binary.copy("abcd", 21)

    assert_compresses_to(input, <<84, 12, "abcd", 254, 4, 0, 62, 4, 0>>)
  end

  test "uses copy-1 chunks instead of invalid tiny copy remainders" do
    assert_compresses_to(:binary.copy("abcd", 17) <> "a", <<69, 12, "abcd", 242, 4, 0, 1, 4>>)
    assert_compresses_to(:binary.copy("abcd", 17) <> "ab", <<70, 12, "abcd", 246, 4, 0, 1, 4>>)
    assert_compresses_to(:binary.copy("abcd", 17) <> "abc", <<71, 12, "abcd", 250, 4, 0, 1, 4>>)
  end

  test "roundtrips fixture files with expected compressed output" do
    Enum.each(@fixture_expectations, fn {path, input_size, compressed_size, compressed_sha256} ->
      input = File.read!(path)
      compressed = assert_roundtrips(input)

      assert byte_size(input) == input_size
      assert byte_size(compressed) == compressed_size
      assert Base.encode16(:crypto.hash(:sha256, compressed), case: :lower) == compressed_sha256
    end)
  end

  test "finds matches in small, lightly repetitive input" do
    input = File.read!("testdata/grammar.lsp")

    assert byte_size(assert_roundtrips(input)) < byte_size(input) * 0.6
  end

  test "keeps compressing after a long incompressible prefix" do
    :rand.seed(:exsss, {1, 2, 3})
    prefix = :rand.bytes(1_000_000)
    text = File.read!("testdata/lcet10.txt")
    compressed = assert_roundtrips(prefix <> text)

    assert byte_size(compressed) - byte_size(prefix) < byte_size(text) * 0.65
  end

  test "roundtrips lengths around the 64 KiB block boundary" do
    :rand.seed(:exsss, {4, 5, 6})
    noise = :rand.bytes(65_540)
    text = :binary.copy("abcdefghijklmnopqrstuvwxyz0123456789", 4_000)

    for block <- [65_536, 131_072], delta <- -5..5 do
      assert_roundtrips(binary_part(text, 0, block + delta))
      assert_roundtrips(binary_part(noise <> noise, 0, min(block + delta, 131_080)))
    end
  end

  test "raw compression memory does not grow with the match history" do
    parent = self()
    # Distinct words keep adding new match keys for the whole input.
    input = for n <- 1..600_000, into: <<>>, do: <<n * 2_654_435_761::little-32, "0000">>

    {pid, monitor_ref} =
      :erlang.spawn_opt(
        fn -> send(parent, {:compressed, self(), SnappyEx.compress(input)}) end,
        [:monitor, {:max_heap_size, %{size: 12_000_000, kill: true, error_logger: false}}]
      )

    assert_receive {:DOWN, ^monitor_ref, :process, ^pid, reason}, 10_000
    assert reason == :normal
    assert_received {:compressed, ^pid, compressed}
    assert SnappyEx.decompress(compressed) == {:ok, input}
  end

  test "raw compression returns a binary without spare capacity" do
    compressed = SnappyEx.compress(File.read!("testdata/html"))

    assert :binary.referenced_byte_size(compressed) == byte_size(compressed)
  end

  test "compression is deterministic across repeated calls" do
    input = :binary.copy("abcdefghijklmnopqrstuvwxyz0123456789", 128)
    expected = SnappyEx.compress(input)

    for _run <- 1..5 do
      assert SnappyEx.compress(input) == expected
    end
  end

  test "compression leaves the process dictionary untouched" do
    keys_before = MapSet.new(:erlang.get_keys())

    assert_roundtrips(:binary.copy("abcdefghijklmnopqrstuvwxyz0123456789", 128))

    assert MapSet.new(:erlang.get_keys()) == keys_before
  end

  test "decompresses a raw snappy literal block" do
    assert SnappyEx.decompress(<<3, 8, "abc">>) == {:ok, "abc"}
  end

  test "decompresses copy commands with overlapping output" do
    assert SnappyEx.decompress(<<5, 0, "a", 1, 1>>) == {:ok, "aaaaa"}
  end

  test "decompresses copy commands with two-byte offsets" do
    # length preamble=9, literal "abc", copy 6 bytes from offset 3
    assert SnappyEx.decompress(<<9, 8, "abc", 22, 3, 0>>) == {:ok, "abcabcabc"}
  end

  test "decompresses copy commands with four-byte offsets" do
    assert SnappyEx.decompress(<<9, 8, "abc", 23, 3, 0, 0, 0>>) == {:ok, "abcabcabc"}
  end

  test "enforces uint32 bounds on the raw snappy length preamble" do
    assert SnappyEx.decompress(<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>) == {:error, :invalid_length}
    assert SnappyEx.decompress(<<0x80, 0x80, 0x80, 0x80, 0x10>>) == {:error, :malformed_preamble}
  end

  test "limits one-shot raw decompression output" do
    input = :binary.copy("abcd", 1_000)
    compressed = SnappyEx.compress(input)

    assert SnappyEx.decompress(compressed, max_output_size: byte_size(input)) == {:ok, input}
    assert SnappyEx.decompress(compressed, max_output_size: byte_size(input) - 1) == {:error, :output_limit_exceeded}
    assert SnappyEx.decompress(<<0>>, max_output_size: 0) == {:ok, <<>>}

    assert SnappyEx.decompress(<<0xFF, 0xFF, 0xFF, 0xFF, 0x0F>>, max_output_size: 1_000) ==
             {:error, :output_limit_exceeded}

    assert_raise ArgumentError, ~r/output_limit_exceeded/, fn ->
      SnappyEx.decompress!(compressed, max_output_size: byte_size(input) - 1)
    end

    assert_raise ArgumentError, ~r/max_output_size/, fn ->
      SnappyEx.decompress(compressed, max_output_size: -1)
    end

    assert_raise ArgumentError, ~r/unknown keys \[:unknown\]/, fn ->
      SnappyEx.decompress(compressed, unknown: true)
    end
  end

  test "rejects malformed raw snappy blocks" do
    assert SnappyEx.decompress(<<>>) == {:error, :empty_input}
    assert SnappyEx.decompress(<<0x80>>) == {:error, :malformed_preamble}
    assert SnappyEx.decompress(<<0x80, 0x80, 0x80, 0x80, 0x80, 0>>) == {:error, :malformed_preamble}
    assert SnappyEx.decompress(<<1>>) == {:error, :invalid_length}
    assert SnappyEx.decompress(<<2, 8, "abc">>) == {:error, :invalid_length}
    assert SnappyEx.decompress(<<1, 1, 0>>) == {:error, :invalid_offset}
    assert SnappyEx.decompress(<<3, 8, "a">>) == {:error, :truncated_literal}
    assert SnappyEx.decompress(<<3, 240>>) == {:error, :truncated_literal}
    assert SnappyEx.decompress(<<5, 0, "a", 1>>) == {:error, :truncated_copy}
    assert SnappyEx.decompress(<<5, 0, "a", 2, 1>>) == {:error, :truncated_copy}
    assert SnappyEx.decompress(<<5, 0, "a", 3, 1, 0, 0>>) == {:error, :truncated_copy}

    assert_raise ArgumentError, fn ->
      SnappyEx.decompress!(<<1, 1, 0>>)
    end
  end

  test "encodes and decodes empty framed snappy streams" do
    assert SnappyEx.compress_framed("") == <<0xFF, 6::little-24, "sNaPpY">>
    assert SnappyEx.decompress_framed(<<0xFF, 6::little-24, "sNaPpY">>) == {:ok, ""}
    assert SnappyEx.decompress_framed(<<>>) == {:ok, ""}
    assert SnappyEx.decompress_framed!(<<>>) == ""
  end

  test "compresses and decompresses framed snappy streams" do
    input = "banana bandana banana bandana"
    compressed = assert_framed_roundtrips(input)

    assert <<0xFF, 6::little-24, "sNaPpY", _chunks::binary>> = compressed
  end

  test "uses uncompressed framed chunks when raw compression would be larger" do
    compressed = assert_framed_roundtrips("abc")

    assert <<0xFF, 6::little-24, "sNaPpY", 0x01, 7::little-24, _checksum::little-32, "abc">> = compressed
  end

  test "uses compressed framed chunks when raw compression is smaller" do
    input = "abcabcabc"
    compressed = assert_framed_roundtrips(input)

    assert <<0xFF, 6::little-24, "sNaPpY", 0x00, 11::little-24, _checksum::little-32, raw::binary>> =
             compressed

    assert SnappyEx.decompress(raw) == {:ok, input}
  end

  test "splits framed streams into 64 KiB chunks" do
    input = :binary.copy("a", 65_537)
    compressed = assert_framed_roundtrips(input)

    assert <<0xFF, 6::little-24, "sNaPpY", first_type, first_length::little-24, first::binary-size(first_length), second_type,
             second_length::little-24, second::binary-size(second_length)>> = compressed

    assert first_type in [0x00, 0x01]
    assert second_type in [0x00, 0x01]
    assert byte_size(first) > 4
    assert byte_size(second) > 4
  end

  test "limits aggregate one-shot framed decompression output" do
    input = :binary.copy("a", 65_537)
    compressed = SnappyEx.compress_framed(input)

    assert SnappyEx.decompress_framed(compressed, max_output_size: byte_size(input)) == {:ok, input}

    assert SnappyEx.decompress_framed(compressed, max_output_size: byte_size(input) - 1) ==
             {:error, :output_limit_exceeded}

    assert SnappyEx.decompress_framed(<<>>, max_output_size: 0) == {:ok, <<>>}

    assert_raise ArgumentError, ~r/output_limit_exceeded/, fn ->
      SnappyEx.decompress_framed!(compressed, max_output_size: byte_size(input) - 1)
    end
  end

  test "accepts compressed framed chunks at the 64 KiB limit" do
    input = :binary.copy("a", 65_536)
    compressed = assert_framed_roundtrips(input)

    assert <<0xFF, 6::little-24, "sNaPpY", 0x00, _chunk::binary>> = compressed
  end

  test "parallel framed compression preserves chunk order" do
    stream_identifier = <<0xFF, 6::little-24, "sNaPpY">>

    chunks = [
      :binary.copy(<<0x11>>, 65_536),
      :binary.copy(<<0x22>>, 65_536),
      :binary.copy(<<0x33>>, 65_536),
      :binary.copy(<<0x44>>, 65_536),
      :binary.copy(<<0x55>>, 257)
    ]

    input = IO.iodata_to_binary(chunks)

    encoded_chunks =
      Enum.map(chunks, fn chunk ->
        <<^stream_identifier::binary, encoded_chunk::binary>> = SnappyEx.compress_framed(chunk)
        encoded_chunk
      end)

    expected = IO.iodata_to_binary([stream_identifier | encoded_chunks])
    compressed = SnappyEx.compress_framed(input)

    assert compressed == expected
    assert SnappyEx.decompress_framed(compressed) == {:ok, input}
  end

  test "framed decompression skips skippable chunks and repeated stream identifiers" do
    stream_identifier = <<0xFF, 6::little-24, "sNaPpY">>
    <<^stream_identifier::binary, data_chunk::binary>> = SnappyEx.compress_framed("ok")

    framed = [
      stream_identifier,
      <<0x80, 3::little-24, "abc">>,
      stream_identifier,
      data_chunk
    ]

    assert SnappyEx.decompress_framed(IO.iodata_to_binary(framed)) == {:ok, "ok"}
  end

  test "one-shot framed decompression discards zero-output chunks" do
    parent = self()
    stream_identifier = <<0xFF, 6::little-24, "sNaPpY">>
    framed = stream_identifier <> :binary.copy(<<0x80, 0::little-24>>, 500_000)

    {pid, monitor_ref} =
      :erlang.spawn_opt(
        fn ->
          result = SnappyEx.decompress_framed(framed, max_output_size: 0)
          send(parent, {:decoded, self(), result})
        end,
        [
          :monitor,
          {:max_heap_size, %{size: 400_000, kill: true, error_logger: false}}
        ]
      )

    receive do
      {:decoded, ^pid, result} ->
        assert result == {:ok, ""}

      {:DOWN, ^monitor_ref, :process, ^pid, reason} ->
        flunk("decoder exceeded its bounded heap: #{inspect(reason)}")
    after
      5_000 -> flunk("decoder did not finish within five seconds")
    end

    assert_receive {:DOWN, ^monitor_ref, :process, ^pid, :normal}
  end

  test "rejects malformed framed snappy streams" do
    stream_identifier = <<0xFF, 6::little-24, "sNaPpY">>
    framed = SnappyEx.compress_framed("abc")
    bad_checksum = binary_part(framed, 0, byte_size(framed) - 1) <> <<0>>
    oversized_raw = <<0x81, 0x80, 0x04, 0x01, 0x00>>
    oversized_payload = <<0::little-32, oversized_raw::binary>>
    oversized_chunk = <<0x00, byte_size(oversized_payload)::little-24, oversized_payload::binary>>

    assert SnappyEx.decompress_framed("abc") == {:error, :missing_stream_identifier}
    assert SnappyEx.decompress_framed(<<0xFF, 5::little-24, "sNaPp">>) == {:error, :invalid_stream_identifier}
    assert SnappyEx.decompress_framed(stream_identifier <> <<0x00, 1, 0>>) == {:error, :truncated_chunk_header}
    assert SnappyEx.decompress_framed(stream_identifier <> <<0x02, 0::little-24>>) == {:error, :unsupported_chunk}
    assert SnappyEx.decompress_framed(stream_identifier <> <<0x00, 3::little-24, "abc">>) == {:error, :invalid_chunk_length}
    assert SnappyEx.decompress_framed(stream_identifier <> oversized_chunk) == {:error, :invalid_chunk_length}
    assert SnappyEx.decompress_framed(bad_checksum) == {:error, :checksum_mismatch}

    assert_raise ArgumentError, fn ->
      SnappyEx.decompress_framed!(stream_identifier <> <<0x02, 0::little-24>>)
    end
  end
end
