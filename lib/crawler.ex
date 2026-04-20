defmodule Crawler do
  @moduledoc """
  Entry point for the training crawler.
  """

  alias Crawler.{DedupTracker, HTTP, Parser, Stats}

  require Logger

  @type summary :: %{
          fetched: non_neg_integer(),
          errors: non_neg_integer(),
          throttled: non_neg_integer(),
          blocked: non_neg_integer(),
          bytes: non_neg_integer(),
          retries: non_neg_integer(),
          elapsed_ms: float()
        }

  @default_concurrency 50
  @default_max_pages 300

  @doc """
  Runs a (BFS) crawl starting from `seed_url`. Returns a summary of how
  many pages were fetched, how many failed, and how long it took.

  Options:

    * `:concurrency` — max in-flight fetches per BFS round (default
      #{@default_concurrency}).
    * `:max_pages` — stop after this many successful fetches (default
      #{@default_max_pages}).

  """
  @spec crawl(String.t(), keyword()) :: summary()
  def crawl(seed_url, opts \\ []) when is_binary(seed_url) and is_list(opts) do
    concurrency = Keyword.get(opts, :concurrency, @default_concurrency)
    max_pages = Keyword.get(opts, :max_pages, @default_max_pages)

    DedupTracker.reset()
    Stats.reset()
    :fresh = DedupTracker.seen_and_mark(seed_url)

    {elapsed_us, _} =
      :timer.tc(fn ->
        run_loop([seed_url], max_pages, concurrency)
      end)

    Map.put(Stats.snapshot(), :elapsed_ms, elapsed_us / 1000)
  end

  defp run_loop([], _max, _conc), do: :ok

  defp run_loop(url_queue, max, conc) do
    if Stats.get(:fetched) >= max do
      :ok
    else
      {batch, rest} = Enum.split(url_queue, conc)

      new_links =
        batch
        |> Task.async_stream(
          &fetch_and_extract/1,
          max_concurrency: conc,
          ordered: false,
          timeout: 30_000,
          on_timeout: :kill_task
        )
        |> Enum.flat_map(fn
          {:ok, {:ok, links}} ->
            Stats.incr(:fetched)
            links

          {:ok, {:error, _reason}} ->
            Stats.incr(:errors)
            []

          {:exit, _reason} ->
            Stats.incr(:errors)
            []
        end)

      fresh_links =
        for url <- new_links,
            DedupTracker.seen_and_mark(url) == :fresh,
            do: url

      run_loop(rest ++ fresh_links, max, conc)
    end
  end

  defp fetch_and_extract(url) do
    case HTTP.fetch(url) do
      {:ok, %{status: status, body: body}} when status in 200..299 ->
        Stats.incr(:bytes, byte_size(body))
        {:ok, Parser.extract_links(body, url)}

      {:ok, %{status: status}} ->
        {:error, {:http, status}}

      {:error, %{reason: reason}} ->
        {:error, reason}
    end
  end
end
