defmodule Crawler.URL do
  @moduledoc """
  URL helpers.
  """

  @type t :: String.t()

  @doc """
  Turns an href found in a page into an absolute URL, resolving it
  against the page it was found on. Fragments are stripped, query
  strings are preserved.

      iex> Crawler.URL.absolutize("/articles/libraries-article-1", "http://localhost:4000/")
      "http://localhost:4000/articles/libraries-article-1"

      iex> Crawler.URL.absolutize("http://localhost:4000/x#frag", "http://localhost:4000/")
      "http://localhost:4000/x"

      iex> Crawler.URL.absolutize("http://localhost:4000/x?new=true", "http://localhost:4000/")
      "http://localhost:4000/x?new=true"

  """
  @spec absolutize(String.t(), t()) :: t()
  def absolutize(href, base) when is_binary(href) and is_binary(base) do
    base
    |> URI.merge(href)
    |> Map.replace!(:fragment, nil)
    |> URI.to_string()
  end

  @doc """
  Returns true when `url` has the same scheme/host/port as `base`.

  ## Examples

      iex> Crawler.URL.same_host?("http://localhost:4000/foo", "http://localhost:4000/bar")
      true

      iex> Crawler.URL.same_host?("https://localhost:4000/foo", "http://localhost:4000/bar")
      false

      iex> Crawler.URL.same_host?("http://localhost:4001/foo", "http://localhost:4002/foo")
      false

  """
  @spec same_host?(t(), t()) :: boolean()
  def same_host?(url, base) when is_binary(url) and is_binary(base) do
    url = URI.new!(url)
    base = URI.new!(base)
    url.scheme == base.scheme and url.host == base.host and url.port == base.port
  end

  @doc """
  Extracts the Hexapedia category slug from a URL, or returns
  `:none` for URLs that aren't category/article URLs (like `/` or `/robots.txt`).

      iex> Crawler.URL.category("http://localhost:4000/category/libraries")
      {:ok, "libraries"}

      iex> Crawler.URL.category("http://localhost:4000/articles/otp-concepts-article-3")
      {:ok, "otp-concepts-article"}

      iex> Crawler.URL.category("http://localhost:4000/")
      :none

      iex> Crawler.URL.category("http://localhost:4000")
      :none

      iex> Crawler.URL.category("http://localhost:4000/foo/bar")
      :none

  """
  @spec category(t()) :: {:ok, String.t()} | :none
  def category(url) when is_binary(url) do
    uri = URI.new!(url)

    case String.split(uri.path || "", "/") do
      ["", "category", category | _rest] -> {:ok, category}
      ["", "articles", article | _rest] -> {:ok, String.replace(article, ~r/-\d+$/, "")}
      _other -> :none
    end
  end
end
