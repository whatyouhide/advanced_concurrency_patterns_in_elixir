defmodule Mix.Tasks.Crawl do
  @moduledoc """
  Runs the crawler against a seed URL.

      mix crawl http://localhost:4000
      mix crawl http://localhost:4000 --concurrency 32 --max-pages 200

  Options:

    * `--concurrency` — BFS parallelism (default 50).
    * `--max-pages`   — stop after this many successful fetches (default 300).

  """

  use Mix.Task

  import Crawler.Formatter

  @shortdoc "Crawl the given URL with the training crawler"

  @requirements ["app.start"]
  @switches [concurrency: :integer, max_pages: :integer]

  @impl Mix.Task
  def run(argv) do
    case OptionParser.parse!(argv, strict: @switches) do
      {opts, [seed_url]} ->
        Mix.shell().info("Starting crawl at #{seed_url}...\n")
        summary = Crawler.crawl(seed_url, opts)
        throughput_s = (summary.fetched + summary.errors) / (summary.elapsed_ms / 1000)

        Mix.shell().info([
          [:magenta, :bright, "=== Crawl summary ==\n\n", :reset],
          format_if_present(summary, :fetched, "Fetched"),
          format_if_present(summary, :errors, "Errors"),
          format_if_present(summary, :throttled, "Throttled"),
          format_if_present(summary, :bytes, "Total bytes", &format_readable_bytes/1),
          if(summary[:timed_out?], do: [:red, "Timed out\n", :reset], else: []),
          [
            :faint,
            "\nElapsed: ",
            :reset,
            "#{format_elapsed_us(summary.elapsed_ms * 1000)} (#{format_readable_size(throughput_s)} pages/s)"
          ],
          ?\n
        ])

      _other ->
        Mix.raise("Usage: mix crawl URL [--concurrency N] [--max-pages N]")
    end
  end

  defp format_if_present(summary, key, title, formatter \\ &to_string/1) do
    case Map.fetch(summary, key) do
      {:ok, count} ->
        [:faint, "#{title}: ", :reset, ?\t, formatter.(count), ?\n]

      :error ->
        []
    end
  end
end
