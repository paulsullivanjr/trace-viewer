defmodule TraceViewerWeb.ReviewerHTML do
  use TraceViewerWeb, :html

  def edit(assigns) do
    ~H"""
    <Layouts.app flash={@flash} reviewer={@reviewer} return_to={@return_to}>
      <div class="mx-auto max-w-md rounded-box border border-base-300 bg-base-100 p-6 shadow-sm">
        <h1 class="text-lg font-semibold">Who's reviewing?</h1>
        <p class="mt-1 text-sm text-base-content/70">
          Your annotations are saved under this name, so teammates reviewing the same traces
          keep separate verdicts. It's remembered in this browser.
        </p>
        <.form for={@form} id="reviewer-form" action={~p"/reviewer"} class="mt-4">
          <input type="hidden" name="return_to" value={@return_to} />
          <.input field={@form[:name]} type="text" label="Your name" autofocus maxlength="40" />
          <.button class="btn btn-primary mt-2 w-full">Save</.button>
        </.form>
      </div>
    </Layouts.app>
    """
  end
end
