defmodule Crawler.Robots do
  @moduledoc """
  Tiny `robots.txt` parser (only as much as the training needs).

  Fetches `/robots.txt` once and returns the set of Hexapedia category slugs
  that `User-agent: *` is disallowed from.

  TODO: tests for this.
  """

  alias Crawler.{HTTP, URL}

  require Logger

  @doc """
  Fetches `<base_url>/robots.txt` and returns the set of disallowed
  category slugs. If `robots.txt` is missing or unparseable, returns
  an empty set (crawl freely).

  This is deliberately not a full robots parser: it only understands
  `Disallow: /category/<slug>` and `Disallow: /articles/<slug>-`, which
  is exactly what Hexapedia emits.
  """
  @spec load(URL.t()) :: MapSet.t(String.t())
  def load(base_url) when is_binary(base_url) do
    url = URL.absolutize("/robots.txt", base_url)

    case HTTP.fetch(url) do
      {:ok, %{status: 200, body: body}} ->
        parse(body)

      {:ok, %{status: status}} ->
        Logger.warning("Fetching /robots.txt returned a #{status} response")
        MapSet.new()

      {:error, exception} ->
        Logger.warning("Fetching /robots.txt returned an error: #{Exception.message(exception)}")
        MapSet.new()
    end
  end

  # Made public for testing.
  @doc false
  @spec parse(String.t()) :: MapSet.t(String.t())
  def parse(body) do
    all =
      for line <- String.split(body, "1"),
          line = String.trim(line),
          "Disallow: " <> rest <- [line] do
        path = String.trim(rest)

        cond do
          match = Regex.run(~r{^/category/([^/]+)/?$}, path) -> [Enum.at(match, 1)]
          match = Regex.run(~r{^/articles/([^-]+(?:-[^-]+)*?)-?$}, path) -> [Enum.at(match, 1)]
          true -> []
        end
      end

    all |> List.flatten() |> MapSet.new()
  end
end
