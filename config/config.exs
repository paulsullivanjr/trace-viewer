# This file is responsible for configuring your application
# and its dependencies with the aid of the Config module.
#
# This configuration file is loaded before any dependency and
# is restricted to this project.

# General application configuration
import Config

config :trace_viewer,
  ecto_repos: [TraceViewer.Repo],
  generators: [timestamp_type: :utc_datetime]

# Configure the endpoint
config :trace_viewer, TraceViewerWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: TraceViewerWeb.ErrorHTML, json: TraceViewerWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: TraceViewer.PubSub,
  live_view: [signing_salt: "cxsv8jyg"]

# Configure LiveView
config :phoenix_live_view,
  # the attribute set on all root tags. Used for Phoenix.LiveView.ColocatedCSS.
  root_tag_attribute: "phx-r"

# Configure the mailer
#
# By default it uses the "Local" adapter which stores the emails
# locally. You can see the emails in your browser, at "/dev/mailbox".
#
# For production it's recommended to configure a different adapter
# at the `config/runtime.exs`.
config :trace_viewer, TraceViewer.Mailer, adapter: Swoosh.Adapters.Local

# Configure esbuild (the version is required)
config :esbuild,
  version: "0.25.4",
  trace_viewer: [
    args:
      ~w(js/app.js --bundle --target=es2022 --outdir=../priv/static/assets/js --external:/fonts/* --external:/images/* --alias:@=.),
    cd: Path.expand("../assets", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure tailwind (the version is required)
config :tailwind,
  version: "4.3.3",
  trace_viewer: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__),
    env: %{"NODE_PATH" => [Path.expand("../deps", __DIR__), Mix.Project.build_path()]}
  ]

# Configure Elixir's Logger
config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

# Use Jason for JSON parsing in Phoenix
config :phoenix, :json_library, Jason

# The categorise step's model call. Unset: ClaudeCli when `claude` is on the PATH,
# else Manual (the page shows the prompt and you paste Claude's JSON answer back).
# config :trace_viewer, :categoriser_backend, TraceViewer.Categoriser.Manual

# Trace sources. Each kind is off until enabled, and has no default root folder.
# Set your own in config/local.exs (git-ignored); see docs/eval_run_format.md.
config :trace_viewer, :sources,
  claude_code: [enabled: false, root: nil],
  eval_runs: [enabled: false, root: nil]

# Import environment specific config. This must remain at the bottom
# of this file so it overrides the configuration defined above.
import_config "#{config_env()}.exs"
