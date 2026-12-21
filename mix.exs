defmodule PeaApiDs4.MixProject do
  use Mix.Project

  def project do
    [
      app: :pea_api_ds4,
      version: "0.1.0",
      description: "Run Pea sessions against a local ds4-server over its /v1/messages endpoint.",
      source_url: "https://github.com/PASDSALT/pea_api_ds4",
      package: [
        licenses: ["MIT"],
        links: %{"GitHub" => "https://github.com/PASDSALT/pea_api_ds4"},
        files: ~w(lib mix.exs README.md LICENSE .formatter.exs guides examples)
      ],
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      dialyzer: dialyzer(),
      aliases: aliases(),
      name: "Pea.API.Ds4",
      docs: &docs/0
    ]
  end

  def cli do
    # `mix check` runs `mix test`, which must not run in :dev.
    [preferred_envs: [check: :test]]
  end

  def application do
    [extra_applications: [:logger]]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Provider behaviour, HTTP transport, and shared test helpers.
      {:pea, "~> 0.2.0"},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      # :test too, so the `docs` step of `mix check` (preferred env: test) can run.
      {:ex_doc, "~> 0.40.3", only: [:dev, :test], runtime: false}
    ]
  end

  # Run Dialyzer last; it is the slowest check.
  defp aliases do
    [
      check: [
        "format --check-formatted",
        "compile --warnings-as-errors",
        "credo --strict",
        "docs --warnings-as-errors",
        "test",
        "dialyzer"
      ]
    ]
  end

  defp docs do
    [
      main: "readme",
      source_ref: "v0.1.0",
      # `mix check` builds docs in :test, where test/support is compiled in.
      filter_modules: fn mod, _meta -> not String.starts_with?(inspect(mod), "Pea.Test.") end,
      extras: ["README.md", "guides/howtos/how-to-test-ds4.md"],
      groups_for_extras: ["How-to guides": ~r"guides/howtos/"],
      groups_for_modules: [Ds4: [~r/^Pea\.API\.Ds4(\.|$)/]]
    ]
  end

  defp dialyzer do
    [
      plt_file: {:no_warn, "priv/plts/project.plt"},
      plt_core_path: "priv/plts",
      # `mix check` runs in :test, where test/support is compiled in; its pollers end
      # in flunk/1, and without :ex_unit that is an unknown function.
      plt_add_apps: [:ex_unit],
      flags: [:error_handling, :unmatched_returns, :extra_return, :missing_return]
    ]
  end
end
