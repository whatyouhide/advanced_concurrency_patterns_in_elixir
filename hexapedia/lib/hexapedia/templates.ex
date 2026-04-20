defmodule Hexapedia.Templates do
  @moduledoc false

  alias Hexapedia.{ContentGenerator, Graph}

  def homepage do
    items =
      Graph.all_categories()
      |> Enum.map_join("\n", fn c ->
        ~s(      <li><a href="/category/#{c.slug}">#{c.name}</a> — #{length(c.articles)} articles</li>)
      end)

    layout("Hexapedia — The Elixir Encyclopedia", """
    <h1>Hexapedia</h1>
    <p>A collaborative-looking encyclopedia of the Elixir ecosystem,
    maintained by nobody in particular.</p>
    <h2>Categories</h2>
    <ul>
    #{items}
    </ul>
    """)
  end

  def category(cat) do
    article_items =
      cat.articles
      |> Enum.map_join("\n", fn slug ->
        case Graph.get_article(slug) do
          {:ok, a} -> ~s(      <li><a href="/articles/#{a.slug}">#{a.title}</a></li>)
          :error -> ""
        end
      end)

    related =
      cat.related
      |> Enum.map_join(" · ", fn slug ->
        case Graph.get_category(slug) do
          {:ok, c} -> ~s(<a href="/category/#{c.slug}">#{c.name}</a>)
          :error -> ""
        end
      end)

    layout("#{cat.name} — Hexapedia", """
    <nav><a href="/">Home</a></nav>
    <h1>#{cat.name}</h1>
    <h2>Articles in this category</h2>
    <ul>
    #{article_items}
    </ul>
    <h2>Related categories</h2>
    <p>#{related}</p>
    """)
  end

  def article(article) do
    see_also =
      article.see_also
      |> Enum.map_join("\n", fn slug ->
        case Graph.get_article(slug) do
          {:ok, a} -> ~s(      <li><a href="/articles/#{a.slug}">#{a.title}</a></li>)
          :error -> ""
        end
      end)

    layout("#{article.title} — Hexapedia", """
    <nav>
      <a href="/">Home</a> &raquo;
      <a href="/category/#{article.category}">#{article.category_name}</a>
    </nav>
    <h1>#{article.title}</h1>
    #{ContentGenerator.body(article.slug)}
    <h2>See also</h2>
    <ul>
    #{see_also}
    </ul>
    """)
  end

  defp layout(title, body) do
    """
    <!DOCTYPE html>
    <html lang="en">
    <head>
      <meta charset="utf-8">
      <meta name="generator" content="hexapedia">
      <title>#{title}</title>
      <style>
        body { font-family: Georgia, serif; max-width: 720px; margin: 2em auto; padding: 0 1em; line-height: 1.55; color: #222; }
        nav { font-size: 0.9em; color: #666; margin-bottom: 1em; }
        a { color: #2b5f8a; }
        h1, h2, h3 { font-family: system-ui, sans-serif; }
        hr { border: none; border-top: 1px solid #ddd; margin: 2em 0 1em; }
        footer { color: #888; font-size: 0.85em; }
      </style>
    </head>
    <body>
    #{body}
    <hr>
    <footer>Hexapedia — a crawler-training corpus. Not a real encyclopedia.</footer>
    </body>
    </html>
    """
  end
end
