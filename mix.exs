defmodule ExTtrpgDevUmbrella.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.20.0",
      elixir: "~> 1.17",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      aliases: aliases(),
      releases: releases(),
      test_coverage: [tool: ExCoveralls],
      dialyzer: [
        plt_file: {:no_warn, "priv/plts/dialyzer.plt"},
        paths: [
          "_build/dev/lib/dice_lib/ebin",
          "_build/dev/lib/ex_ttrpg_dev/ebin",
          "_build/dev/lib/ttrpg_dev_cli/ebin"
        ]
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test,
        "coveralls.github": :test,
        "coveralls.lcov": :test
      ]
    ]
  end

  defp releases do
    [
      ttrpg_dev_engine: [
        applications: [ttrpg_dev_cli: :permanent],
        steps: [:assemble, &Burrito.wrap/1],
        burrito: [
          # Set TTRPG_DEV_DEBUG=true at build time to enable verbose Burrito
          # startup output in the resulting binary (Zig debug log level).
          debug: System.get_env("TTRPG_DEV_DEBUG") == "true",
          targets: [
            linux: [os: :linux, cpu: :x86_64],
            macos: [os: :darwin, cpu: :x86_64],
            macos_arm: [os: :darwin, cpu: :aarch64],
            windows: [os: :windows, cpu: :x86_64]
          ]
        ]
      ]
    ]
  end

  defp aliases do
    [
      escript: ["do --app ttrpg_dev_cli escript.build"]
    ]
  end

  defp deps do
    [
      {:burrito, "~> 1.0"},
      {:excoveralls, "~> 0.18", only: :test}
    ]
  end
end
