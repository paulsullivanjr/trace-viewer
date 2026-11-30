defmodule TraceViewerWeb.ReviewerController do
  use TraceViewerWeb, :controller

  alias TraceViewerWeb.Reviewer

  def edit(conn, params) do
    name = get_session(conn, "reviewer")
    render_form(conn, name || "", Reviewer.safe_return_to(params["return_to"]), [])
  end

  def update(conn, params) do
    name = get_in(params, ["reviewer", "name"])
    return_to = Reviewer.safe_return_to(params["return_to"])

    case Reviewer.clean_name(name) do
      {:ok, name} ->
        conn
        |> put_session("reviewer", name)
        |> put_flash(:info, "Reviewing as #{name}")
        |> redirect(to: return_to)

      :error ->
        conn
        |> put_status(:unprocessable_entity)
        |> render_form(name || "", return_to, name: {"Enter a name of 1 to 40 characters", []})
    end
  end

  defp render_form(conn, name, return_to, errors) do
    render(conn, :edit,
      page_title: "Your name",
      form: Phoenix.Component.to_form(%{"name" => name}, as: :reviewer, errors: errors),
      return_to: return_to,
      reviewer: get_session(conn, "reviewer")
    )
  end
end
