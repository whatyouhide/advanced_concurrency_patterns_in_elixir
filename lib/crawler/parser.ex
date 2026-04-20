defmodule Crawler.Parser do
  @moduledoc """
  Pulls outbound links from an HTML response body.

  This is a thing wrapper around Floki. This needs no edits.
  """

  alias Crawler.URL

  @doc """
  Parses `html` and returns same-host absolute URLs found in `<a href>`
  elements.

  Anchor-only hrefs (`#section`), `mailto:`, `javascript:`, and off-host
  links are filtered out.
  """
  @spec extract_links(binary(), URL.t()) :: [URL.t()]
  def extract_links(html, base_url) when is_binary(html) do
    case Floki.parse_document(html) do
      {:ok, document} ->
        document
        |> Floki.find("a[href]")
        |> Floki.attribute("href")
        |> Stream.filter(&crawlable_href?/1)
        |> Stream.map(&URL.absolutize(&1, base_url))
        |> Stream.filter(&URL.same_host?(&1, base_url))
        |> Enum.uniq()

      _other ->
        []
    end
  end

  defp crawlable_href?(""), do: false
  defp crawlable_href?("mailto:" <> _rest), do: false
  defp crawlable_href?("javascript:" <> _rest), do: false
  defp crawlable_href?("tel:" <> _rest), do: false
  defp crawlable_href?(_other), do: true
end
