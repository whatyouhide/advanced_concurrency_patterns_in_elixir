defmodule Hexapedia.Router do
  use Plug.Router

  alias Hexapedia.{Graph, RateLimiter, Templates}

  plug :match
  plug :global_rate_limit
  plug :dispatch

  @robots_body """
  User-agent: *
  Disallow: /category/testing
  Disallow: /articles/testing-
  """

  def init(opts), do: opts

  defp global_rate_limit(%Plug.Conn{request_path: "/robots.txt"} = conn, _opts), do: conn

  defp global_rate_limit(conn, _opts) do
    case RateLimiter.check_global() do
      :ok -> conn
      :rate_limited -> conn |> send_429() |> halt()
    end
  end

  get "/" do
    html(conn, 200, Templates.homepage())
  end

  get "/robots.txt" do
    conn
    |> put_resp_content_type("text/plain")
    |> send_resp(200, @robots_body)
  end

  get "/category/:slug" do
    with {:ok, cat} <- Graph.get_category(slug),
         :ok <- RateLimiter.check_category(slug) do
      html(conn, 200, Templates.category(cat))
    else
      :error -> not_found(conn)
      :rate_limited -> send_429(conn)
    end
  end

  get "/articles/:slug" do
    case Graph.get_article(slug) do
      {:ok, article} -> handle_article(conn, article)
      :error -> not_found(conn)
    end
  end

  match _ do
    not_found(conn)
  end

  defp handle_article(conn, article) do
    case RateLimiter.check_category(article.category) do
      :rate_limited -> send_429(conn)
      :ok -> apply_behavior(conn, article, Graph.category_behavior(article.category))
    end
  end

  defp apply_behavior(conn, article, :slow) do
    count = Graph.bump_counter(article.slug)
    Process.sleep(slow_delay(article.slug, count))
    html(conn, 200, Templates.article(article))
  end

  defp apply_behavior(conn, article, :flaky) do
    count = Graph.bump_counter(article.slug)
    error_rate = :persistent_term.get({Hexapedia, :error_rate})
    threshold = round(error_rate * 10)

    if rem(count - 1, 10) < threshold do
      conn
      |> put_resp_content_type("text/plain")
      |> send_resp(503, "Service Unavailable\n")
    else
      html(conn, 200, Templates.article(article))
    end
  end

  defp apply_behavior(conn, article, _behavior) do
    html(conn, 200, Templates.article(article))
  end

  defp slow_delay(slug, count) do
    min_ms = :persistent_term.get({Hexapedia, :slow_min_ms})
    max_ms = :persistent_term.get({Hexapedia, :slow_max_ms})
    range = max(max_ms - min_ms, 0)
    min_ms + rem(:erlang.phash2({slug, count}), range + 1)
  end

  defp send_429(conn) do
    conn
    |> put_resp_header("retry-after", "2")
    |> put_resp_content_type("text/plain")
    |> send_resp(429, "Too Many Requests\n")
  end

  defp html(conn, status, body) do
    conn
    |> put_resp_content_type("text/html")
    |> send_resp(status, body)
  end

  defp not_found(conn) do
    conn
    |> put_resp_content_type("text/html")
    |> send_resp(
      404,
      "<!doctype html><html><head><meta name=\"generator\" content=\"hexapedia\">" <>
        "<title>Not found - Hexapedia</title></head>" <>
        "<body><h1>404 Not Found</h1><p><a href=\"/\">Home</a></p></body></html>"
    )
  end
end
