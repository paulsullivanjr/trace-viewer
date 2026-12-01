defmodule TraceViewerWeb.Hotkeys do
  @moduledoc "The `?` hotkey overlay, shared by every page that has hotkeys."
  use Phoenix.Component

  alias Phoenix.LiveView.JS

  @doc "A hidden overlay listing `{keys, action}` pairs; a page's hook toggles `#hotkey-overlay`."
  attr :keys, :list, required: true

  def overlay(assigns) do
    ~H"""
    <div
      id="hotkey-overlay"
      class="fixed inset-0 z-50 hidden items-center justify-center bg-black/40 p-4"
      phx-click={JS.hide(to: "#hotkey-overlay")}
    >
      <div class="w-full max-w-sm rounded-box bg-base-100 p-5 shadow-xl">
        <h2 class="mb-3 font-semibold">Hotkeys</h2>
        <dl class="space-y-1.5 text-sm">
          <div :for={{keys, action} <- @keys} class="flex justify-between gap-4">
            <dt><kbd class="kbd kbd-sm">{keys}</kbd></dt>
            <dd class="text-base-content/70">{action}</dd>
          </div>
        </dl>
      </div>
    </div>
    """
  end
end
