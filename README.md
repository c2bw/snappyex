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
excrc32c 0.2.1, snappyrex 0.2.0, jhn_stdlib 5.12.2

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
Snappyrex.compress/1 raw                263.94        3.79 ms    ±11.96%        3.70 ms        5.46 ms
Snappyrex.compress/2 frame              236.94        4.22 ms     ±6.72%        4.23 ms        5.12 ms
SnappyEx.compress_framed/1 frame         57.95       17.26 ms    ±13.31%       16.66 ms       24.01 ms
SnappyEx.compress/1 raw                  16.27       61.47 ms    ±11.98%       58.69 ms       78.34 ms
jhn_snappy.compress/2 frame               0.86     1160.76 ms     ±0.00%     1160.76 ms     1160.76 ms
jhn_snappy.compress/2 raw                 0.51     1963.61 ms     ±0.00%     1963.61 ms     1963.61 ms

Comparison:
Snappyrex.compress/1 raw                263.94
Snappyrex.compress/2 frame              236.94 - 1.11x slower +0.43 ms
SnappyEx.compress_framed/1 frame         57.95 - 4.55x slower +13.47 ms
SnappyEx.compress/1 raw                  16.27 - 16.23x slower +57.68 ms
jhn_snappy.compress/2 frame               0.86 - 306.37x slower +1156.97 ms
jhn_snappy.compress/2 raw                 0.51 - 518.27x slower +1959.82 ms

##### With input lite corpus #####
Name                                         ips        average  deviation         median         99th %
Snappyrex.decompress/1 raw                993.81        1.01 ms    ±16.28%        0.99 ms        1.51 ms
Snappyrex.decompress/2 frame              369.21        2.71 ms    ±19.49%        2.57 ms        5.50 ms
SnappyEx.decompress/1 raw                  51.58       19.39 ms    ±15.16%       18.50 ms       29.66 ms
SnappyEx.decompress_framed/1 frame         46.71       21.41 ms     ±9.19%       20.70 ms       27.18 ms
jhn_snappy.uncompress/2 frame              37.33       26.79 ms     ±9.54%       25.68 ms       32.01 ms
jhn_snappy.uncompress/2 raw                37.31       26.80 ms    ±17.21%       25.87 ms       39.18 ms

Comparison:
Snappyrex.decompress/1 raw                993.81
Snappyrex.decompress/2 frame              369.21 - 2.69x slower +1.70 ms
SnappyEx.decompress/1 raw                  51.58 - 19.27x slower +18.38 ms
SnappyEx.decompress_framed/1 frame         46.71 - 21.28x slower +20.40 ms
jhn_snappy.uncompress/2 frame              37.33 - 26.62x slower +25.78 ms
jhn_snappy.uncompress/2 raw                37.31 - 26.64x slower +25.80 ms
```
