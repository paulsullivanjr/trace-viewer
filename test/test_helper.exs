if System.get_env("E2E") == "1" do
  # Browser tests: `mix test.e2e`.
  {:ok, _} = PhoenixTest.Playwright.Supervisor.start_link()
  Application.put_env(:phoenix_test, :base_url, TraceViewerWeb.Endpoint.url())
  ExUnit.start()
else
  ExUnit.start(exclude: [:e2e])
end

Ecto.Adapters.SQL.Sandbox.mode(TraceViewer.Repo, :manual)
