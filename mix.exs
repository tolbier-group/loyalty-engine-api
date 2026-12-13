defmodule LoyaltyEngine.Umbrella.MixProject do
  use Mix.Project

  def project do
    [
      apps_path: "apps",
      version: "0.1.0",
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      # Test support uses ExUnit, which comes with Elixir and is not a dependency.
      dialyzer: [
        plt_add_apps: [:ex_unit, :mix],
        plt_local_path: "priv/plts",
        plt_core_path: "priv/plts"
      ],
      aliases: aliases(),
      listeners: [Phoenix.CodeReloader],
      releases: releases()
    ]
  end

  # One release with both applications, deployed to Fly.io (docs/DEPLOYMENT.md).
  defp releases do
    [
      loyalty_engine_api: [
        applications: [loyalty_engine: :permanent, loyalty_engine_api: :permanent]
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [quality: :test]
    ]
  end

  defp deps do
    [
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.19.0", only: [:dev, :test], runtime: false}
    ]
  end

  # Exports the OpenAPI document of the API, committed so clients can read it
  # without running the server (D40).
  @openapi_export "openapi.spec.json --spec LoyaltyEngineApi.ApiSpec --pretty=true " <>
                    "--start-app=false --vendor-extensions=false apps/loyalty_engine_api/openapi.json"

  # The partner's document, public, apart from the internal one (D63).
  @partner_openapi_export "openapi.spec.json --spec LoyaltyEngineApi.PartnerApiSpec " <>
                            "--pretty=true --start-app=false --vendor-extensions=false " <>
                            "apps/loyalty_engine_api/openapi.partner.json"

  defp aliases do
    [
      setup: ["cmd mix setup"],
      "openapi.export": &export_openapi(&1, []),
      # Runs every request file against a throwaway server and database (D41).
      requests: &run_requests/1,
      # The single quality command of D6, used locally and in CI. Forcing the
      # compilation shows every warning, including Boundary violations. The
      # audits fail on a locked dependency that is retired (hex.audit) or has
      # a security advisory (deps.audit), and Sobelow on any finding of its
      # security checks not skipped in the code with its reason.
      quality: [
        "hex.audit",
        "deps.audit",
        &sobelow/1,
        "compile --force --warnings-as-errors",
        "format --check-formatted",
        "deps.unlock --check-unused",
        "credo --strict",
        &export_openapi(&1, ["--check=true"]),
        "dialyzer",
        "test --cover"
      ]
    ]
  end

  # Each application of the umbrella, through the same task, which Mix runs
  # once per alias unless rerun. Private skips the check for a newer version.
  defp sobelow(_args) do
    for app <- ["loyalty_engine", "loyalty_engine_api"] do
      Mix.Task.rerun("sobelow", ~w(--root apps/#{app} --private --skip --exit low --compact))
    end
  end

  # Both documents, through the same task, which Mix runs once per alias
  # unless rerun.
  defp export_openapi(_args, options) do
    for export <- [@openapi_export, @partner_openapi_export] do
      Mix.Task.rerun(
        "openapi.spec.json",
        OptionParser.split(export) |> tl() |> Kernel.++(options)
      )
    end
  end

  defp run_requests(args) do
    {_output, status} = System.cmd(Path.expand("bin/requests", __DIR__), args, into: IO.stream())
    if status != 0, do: exit({:shutdown, status})
  end
end
