defmodule SnappyEx.MixProject do
  use Mix.Project

  @version "0.1.3"
  @url "https://github.com/c2bw/snappyex"

  def project do
    [
      app: :snappyex,
      version: @version,
      elixir: "~> 1.18",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      package: package(),
      docs: docs(),
      description: "Pure Elixir implementation of raw Snappy block and framed Snappy stream compression."
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      {:benchee, "~> 1.5", only: :bench, runtime: false},
      {:ex_doc, "~> 0.37.3", only: :dev, runtime: false},
      {:snappyrex, "~> 0.2.0", only: :bench},
      {:jhn_stdlib, "~> 5.12", only: :bench},
      {:excrc32c, "~> 0.2"}
    ]
  end

  # Benchmark-only dependencies live in the :bench environment.
  def cli do
    [preferred_envs: [bench: :bench, "bench.lite": :bench]]
  end

  defp aliases do
    [
      bench: "run bench/bench.exs",
      "bench.lite": "run bench/bench_lite.exs"
    ]
  end

  defp package do
    [
      name: "snappyex",
      source_url: @url,
      files: ["lib", "mix.exs", "mix.lock", "README.md", "LICENSE"],
      licenses: ["MIT"],
      links: %{"GitHub" => @url}
    ]
  end

  defp docs do
    [
      main: "readme",
      name: "SnappyEx",
      canonical: "https://hexdocs.pm/snappyex",
      source_url: @url,
      extras: ["README.md", "LICENSE"]
    ]
  end
end
