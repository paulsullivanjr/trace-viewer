defmodule TraceViewerWeb.ReviewerControllerTest do
  use TraceViewerWeb.ConnCase, async: true

  test "GET /reviewer shows the name form", %{conn: conn} do
    html = conn |> get(~p"/reviewer?#{[return_to: "/traces?source=1"]}") |> html_response(200)
    doc = LazyHTML.from_document(html)

    assert LazyHTML.query(doc, "#reviewer-form input[name='reviewer[name]']") |> Enum.count() ==
             1

    assert LazyHTML.query(
             doc,
             "#reviewer-form input[name='return_to'][value='/traces?source=1']"
           )
           |> Enum.count() == 1
  end

  test "the form shows the current name", %{conn: conn} do
    conn = conn |> init_test_session(%{"reviewer" => "Ana"}) |> get(~p"/reviewer")
    doc = LazyHTML.from_document(html_response(conn, 200))

    assert LazyHTML.query(doc, "#reviewer-form input[name='reviewer[name]'][value='Ana']")
           |> Enum.count() == 1
  end

  test "POST stores the trimmed name in the session and goes back", %{conn: conn} do
    conn =
      post(conn, ~p"/reviewer", %{
        "reviewer" => %{"name" => "  Ana  "},
        "return_to" => "/traces?source=1"
      })

    assert redirected_to(conn) == "/traces?source=1"
    assert get_session(conn, "reviewer") == "Ana"
  end

  test "POST without a return path goes to the Traces page", %{conn: conn} do
    conn = post(conn, ~p"/reviewer", %{"reviewer" => %{"name" => "Ana"}})
    assert redirected_to(conn) == ~p"/traces"
  end

  for return_to <- ["//evil.example", "https://evil.example/x", "traces", "/\\evil.example"] do
    test "never redirects off the site (#{return_to})", %{conn: conn} do
      conn =
        post(conn, ~p"/reviewer", %{
          "reviewer" => %{"name" => "Ana"},
          "return_to" => unquote(return_to)
        })

      assert redirected_to(conn) == ~p"/traces"
    end
  end

  test "a blank or too long name is refused and nothing is stored", %{conn: conn} do
    for name <- ["   ", String.duplicate("a", 41)] do
      conn = post(conn, ~p"/reviewer", %{"reviewer" => %{"name" => name}})
      assert html_response(conn, 422) =~ "reviewer-form"
      assert get_session(conn, "reviewer") == nil
    end
  end
end
