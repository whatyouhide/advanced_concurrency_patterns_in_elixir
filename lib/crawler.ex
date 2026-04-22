defmodule Crawler do
  @moduledoc """
  Entry point for the training crawler.
  """

  alias Crawler.{Controller, DedupTracker, Parser, Robots, Stats, URL}

  require Logger

  @type summary :: %{
          fetched: non_neg_integer(),
          errors: non_neg_integer(),
          throttled: non_neg_integer(),
          blocked: non_neg_integer(),
          bytes: non_neg_integer(),
          retries: non_neg_integer(),
          timed_out?: boolean(),
          elapsed_ms: float()
        }

  @default_concurrency 50
  @default_max_pages 300

  @enforce_keys [:robots]
  defstruct inflight: 0, timed_out?: false, robots: nil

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
    _concurrency = Keyword.get(opts, :concurrency, @default_concurrency)
    max_pages = Keyword.get(opts, :max_pages, @default_max_pages)

    DedupTracker.reset()
    Stats.reset()
    :fresh = DedupTracker.seen_and_mark(seed_url)

    robots = Robots.load(seed_url)
    Logger.info("robots.txt loaded: #{inspect(MapSet.to_list(robots))} disallowed")

    state = %__MODULE__{robots: robots}

    {elapsed_us, state} =
      :timer.tc(fn ->
        run_loop([seed_url], max_pages, state)
      end)

    Stats.snapshot()
    |> Map.put(:elapsed_ms, elapsed_us / 1000)
    |> Map.put(:timed_out?, state.timed_out?)
  end

  defp run_loop(url_queue, max, state) do
    if Stats.get(:fetched) >= max do
      state
    else
      dispatched =
        Enum.count(url_queue, fn url ->
          dispatch_fetch_request(state, url)
        end)

      state = update_in(state.inflight, &(&1 + dispatched))

      if state.inflight == 0 do
        state
      else
        await_next_result(max, state)
      end
    end
  end

  defp await_next_result(max, state) do
    receive do
      {:crawl_result, _slug, url, result} ->
        state = update_in(state.inflight, &(&1 - 1))

        new_urls =
          case result do
            {:ok, body} ->
              Stats.incr(:fetched)
              Stats.incr(:bytes, byte_size(body))

              body
              |> Parser.extract_links(url)
              |> Enum.filter(&(DedupTracker.seen_and_mark(&1) == :fresh))

            {:http_error, 429} ->
              Stats.incr(:throttled)
              []

            {:http_error, _status} ->
              Stats.incr(:errors)
              []

            {:error, _reason} ->
              Stats.incr(:errors)
              []

            :shutdown ->
              []
          end

        run_loop(new_urls, max, state)
    after
      60_000 ->
        put_in(state.timed_out?, true)
    end
  end

  defp dispatch_fetch_request(state, url) do
    slug =
      case URL.category(url) do
        {:ok, slug} -> slug
        :none -> "_default"
      end

    if slug in state.robots do
      Stats.incr(:blocked)
      Logger.debug("URL blocked by robots.txt: #{url}")
      false
    else
      {:ok, _pid} = Controller.ensure_started(slug, self())
      :ok = Controller.request(slug, url)
      true
    end
  end
end
