defmodule LoyaltyEngineApi.MixProject do
  use Mix.Project

  def project do
    [
      app: :loyalty_engine_api,
      version: "0.1.0",
      build_path: "../../_build",
      config_path: "../../config/config.exs",
      deps_path: "../../deps",
      lockfile: "../../mix.lock",
      elixir: "~> 1.20",
      compilers: [:boundary] ++ Mix.compilers(),
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      # The API has no coverage threshold (D6), but its summary is shown.
      test_coverage: [summary: [threshold: 0], ignore_modules: [LoyaltyEngineApi.ConnCase]],
      listeners: [Phoenix.CodeReloader]
    ]
  end

  def application do
    [
      mod: {LoyaltyEngineApi.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      {:boundary, "~> 0.12.0", runtime: false},
      {:mox, "~> 1.3", only: :test},
      {:phoenix, "~> 1.8.18"},
      {:corsica, "~> 2.1"},
      {:loyalty_engine, in_umbrella: true},
      {:jason, "~> 1.2"},
      {:bandit, "~> 1.5"},
      {:open_api_spex, "~> 3.21"},
      {:hammer, "~> 7.6"},
      {:swoosh, "~> 1.30"}
    ]
  end

  defp aliases do
    [
      setup: ["deps.get"]
    ]
  end
end
