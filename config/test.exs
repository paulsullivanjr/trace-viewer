import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :trace_viewer, TraceViewer.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "trace_viewer_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :trace_viewer, TraceViewerWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "jG9J4xn10ypEiKebxBJulEncrCgLe8GmunmRIqsE2u32CBXwBqtTPwfM28CBeZ+Z",
  server: false

# In test we don't send emails
config :trace_viewer, TraceViewer.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

# Reviewer name when the browser hasn't chosen one. Normally read from
# `git config user.name`; fixed to nil in tests so they don't depend on the machine.
config :trace_viewer, :default_reviewer, nil

# The categorise step calls a fake `claude` in tests, never the real one.
config :trace_viewer, :claude_cmd, Path.expand("../test/support/bin/fake_claude", __DIR__)
config :trace_viewer, :categoriser_backend, TraceViewer.Categoriser.ClaudeCli

# Both kinds on, with no root, so tests add their own sources.
config :trace_viewer, :sources,
  claude_code: [enabled: true, root: nil],
  eval_runs: [enabled: true, root: nil]

# Browser tests share the test's sandboxed transaction (see TraceViewerWeb.Sandbox).
config :trace_viewer, :sql_sandbox, true

# Browser tests (`mix test.e2e`): their own database, a running server, a fixed reviewer.
if System.get_env("E2E") == "1" do
  config :trace_viewer, TraceViewer.Repo, database: "trace_viewer_e2e"
  config :trace_viewer, TraceViewerWeb.Endpoint, server: true
  config :trace_viewer, :default_reviewer, "e2e"
  config :trace_viewer, :categoriser_backend, TraceViewer.Categoriser.Manual

  config :phoenix_test,
    otp_app: :trace_viewer,
    playwright: [screenshot_dir: "test/e2e_screenshots", ecto_sandbox_stop_owner_delay: 100]
end
