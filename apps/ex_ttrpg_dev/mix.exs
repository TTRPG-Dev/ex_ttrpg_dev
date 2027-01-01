defmodule ExTTRPGDev.MixProject do
  use Mix.Project

  def project do
    [
      app: :ex_ttrpg_dev,
      version: "0.17.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      description: description(),
      package: package(),
      name: "ExTTRPGDev",
      source_url: "https://github.com/TTRPG-Dev/ex_ttrpg_dev",
      docs: docs(),
      test_coverage: [tool: ExCoveralls],
      test_ignore_filters: [~r{^test/support/}],
      dialyzer: [plt_file: {:no_warn, "priv/plts/dialyzer.plt"}]
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test,
        "coveralls.github": :test
      ]
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:ex_doc, "~> 0.40", only: :dev, runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev], runtime: false},
      {:jason, "~> 1.4"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:excoveralls, "~> 0.18", only: :test},
      {:faker, "~> 0.18"},
      {:toml_elixir, "~> 3.1"},
      {:abacus, "~> 2.1"},
      {:libgraph, "~> 0.16"},
      dice_lib_dep()
    ]
  end

  # In-umbrella for development and CI; the published version when
  # publishing to Hex, which can't express an umbrella dependency (it
  # would leave dice_lib out of the package's requirements). The release
  # workflow sets the requirement to the in-umbrella dice_lib's version or
  # a later one on its release line (`~> 0.Y.Z` while dice_lib is 0.x,
  # where a minor release may break; `>= X.Y.Z and < X+1.0.0` from 1.0)
  # and publishes dice_lib first.
  defp dice_lib_dep do
    if System.get_env("HEX_PUBLISH") == "true",
      do: {:dice_lib, "~> 0.2.0"},
      else: {:dice_lib, in_umbrella: true}
  end

  defp description do
    "Rules engine and character library for tabletop RPGs. Rule systems are " <>
      "data (TOML), not code: load and evaluate any system's rules, then " <>
      "generate, level up and save characters. Pre-1.0: expect breaking changes."
  end

  defp package do
    [
      licenses: ["AGPL-3.0-or-later"],
      links: %{"GitHub" => "https://github.com/TTRPG-Dev/ex_ttrpg_dev"}
    ]
  end

  defp docs do
    [
      main: "readme",
      extras: ["README.md", "CHANGELOG.md", "LICENSE"]
    ]
  end
end
