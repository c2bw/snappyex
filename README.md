# SnappyEx

**`SnappyEx`** is a pure Elixir implementation for raw Snappy block and framed Snappy
stream compression/decompression.


As shown in the benchmark results below, SnappyEx is slower than the *Rust-based NIF* [`Snappyrex`](https://github.com/c2bw/snappyrex).
*Only use SnappyEx if you need a pure Elixir implementation or performance is not crucial to your application.* 


## Usage

Compress and decompress Snappy blocks:

```elixir
input = "banana bandana"
compressed = SnappyEx.compress(input)

SnappyEx.decompress(compressed)
#=> {:ok, "banana bandana"}

SnappyEx.decompress!(compressed)
#=> "banana bandana"
```

Compress and decompress Snappy framed streams:

```elixir
input = "banana bandana"
compressed = SnappyEx.compress_framed(input)

SnappyEx.decompress_framed(compressed)
#=> {:ok, "banana bandana"}
```

When decompressing untrusted input, bound the returned data with
`max_output_size`, expressed in uncompressed bytes. Raw blocks are rejected
from their declared size before decoding, while framed streams enforce the
limit across all chunks:

```elixir
SnappyEx.decompress(SnappyEx.compress(input), max_output_size: 1_000_000)
SnappyEx.decompress_framed(SnappyEx.compress_framed(input), max_output_size: 1_000_000)
```

Process framed streams lazily when the complete input or output should not be kept in
memory:

```elixir
output =
  ["banana ", ["ban", "dana"]]
  |> SnappyEx.compress_framed_stream()
  |> SnappyEx.decompress_framed_stream(max_output_size: 1_000_000)
  |> Enum.to_list()
  |> IO.iodata_to_binary()

output
#=> "banana bandana"
```

Both streaming functions accept arbitrarily split iodata enumerables. They produce
lazy streams, so errors from framed decompression are raised while the result is
enumerated. If a consumer stops early, unread input is not consumed or validated.

## Development

Run the test suite:

```shell
mix test
```

Run the Benchee benchmark against Snappyrex and `jhn_stdlib`:

```shell
mix bench
```

The default run uses every file in `testdata/`, skips warmup, and skips memory timing
so it returns quickly. Use `BENCH_FILES`, `BENCH_WARMUP`, `BENCH_TIME`, and
`BENCH_MEMORY_TIME` to change the corpus or timing window:

```shell
BENCH_FILES=testdata/alice29.txt BENCH_TIME=3 BENCH_MEMORY_TIME=1 mix bench
```

### Lite Benchmark Results

`mix bench.lite`:

```
Input sizes
  alice29.txt: 152089 bytes
  html: 102400 bytes
  urls.10K: 712086 bytes
  combined: 966575 bytes

Compressed sizes
  preparing lite corpus...
  lite corpus: SnappyEx raw=424965 bytes, SnappyEx frame=453776 bytes, snappyrex raw=448735 bytes, snappyrex frame=448907 bytes, jhn_snappy raw=632955 bytes, jhn_snappy frame=652665 bytes

CPU Information: Intel(R) Xeon(R) Gold 5118 CPU @ 2.30GHz
Elixir 1.20.2
Erlang 29.0.4
snappyrex 0.2.0, jhn_stdlib 5.12.2

Benchmark suite executing with the following configuration:
warmup: 0 ns
time: 1 s
memory time: 0 ns
reduction time: 0 ns
parallel: 1
inputs: lite corpus
Estimated total run time: 6 s
Excluding outliers: false

##### With input lite corpus #####
Name                                       ips        average  deviation         median         99th %
Snappyrex.compress/1 raw                263.98        3.79 ms     ±8.99%        3.80 ms        5.32 ms
Snappyrex.compress/2 frame              244.33        4.09 ms     ±5.89%        4.06 ms        4.72 ms
SnappyEx.compress_framed/1 frame         57.09       17.52 ms    ±17.74%       17.05 ms       34.31 ms
SnappyEx.compress/1 raw                  16.72       59.79 ms    ±20.92%       56.64 ms      104.40 ms
jhn_snappy.compress/2 frame               0.84     1185.59 ms     ±0.00%     1185.59 ms     1185.59 ms
jhn_snappy.compress/2 raw                 0.50     2000.29 ms     ±0.00%     2000.29 ms     2000.29 ms

Comparison:
Snappyrex.compress/1 raw                263.98
Snappyrex.compress/2 frame              244.33 - 1.08x slower +0.30 ms
SnappyEx.compress_framed/1 frame         57.09 - 4.62x slower +13.73 ms
SnappyEx.compress/1 raw                  16.72 - 15.78x slower +56.00 ms
jhn_snappy.compress/2 frame               0.84 - 312.98x slower +1181.81 ms
jhn_snappy.compress/2 raw                 0.50 - 528.04x slower +1996.50 ms

##### With input lite corpus #####
Name                                         ips        average  deviation         median         99th %
Snappyrex.decompress/1 raw                919.42        1.09 ms    ±22.83%        1.02 ms        1.83 ms
Snappyrex.decompress/2 frame              367.35        2.72 ms    ±22.43%        2.58 ms        3.91 ms
SnappyEx.decompress/1 raw                  47.37       21.11 ms    ±23.77%       19.96 ms       45.88 ms
SnappyEx.decompress_framed/1 frame         36.41       27.46 ms     ±8.60%       27.19 ms       36.28 ms
jhn_snappy.uncompress/2 raw                33.42       29.93 ms    ±20.48%       28.61 ms       46.01 ms
jhn_snappy.uncompress/2 frame              30.26       33.04 ms    ±25.79%       29.39 ms       69.75 ms

Comparison:
Snappyrex.decompress/1 raw                919.42
Snappyrex.decompress/2 frame              367.35 - 2.50x slower +1.63 ms
SnappyEx.decompress/1 raw                  47.37 - 19.41x slower +20.02 ms
SnappyEx.decompress_framed/1 frame         36.41 - 25.25x slower +26.38 ms
jhn_snappy.uncompress/2 raw                33.42 - 27.52x slower +28.84 ms
jhn_snappy.uncompress/2 frame              30.26 - 30.38x slower +31.96 ms
```
