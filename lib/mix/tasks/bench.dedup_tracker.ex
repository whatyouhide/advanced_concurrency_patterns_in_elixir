defmodule Mix.Tasks.Bench.DedupTracker do
  @moduledoc """
  Runs `Crawler.Benchmark.run/1` against the current `DedupTracker`.

      mix bench.dedup_tracker
      mix bench.dedup_tracker --tasks 128 --ops 10000

  Options:

    * `--tasks` — number of concurrent tasks (default 64).
    * `--ops`   — operations per task (default 5000).
    *
  """

  use Mix.Task

  import Crawler.Formatter
  import IO.ANSI

  @shortdoc "Benchmark the dedup tracker"

  @requirements ["app.start"]
  @switches [tasks: :integer, ops: :integer]
  @default_tasks 64
  @default_ops_per_task 5000

  @impl Mix.Task
  def run(argv) do
    case OptionParser.parse!(argv, strict: @switches) do
      {opts, [mode]} when mode in ["single", "partitioned"] ->
        run(
          mode,
          Keyword.get(opts, :tasks, @default_tasks),
          Keyword.get(opts, :ops, @default_ops_per_task)
        )

      _other ->
        Mix.raise("""
        Usage: mix bench.dedup_tracker MODE [--tasks N] [--ops O]
        """)
    end
  end

  defp run(mode, tasks, ops) do
    dedup_tracker_mod =
      case mode do
        "single" -> Crawler.DedupTracker.Single
        "partitioned" -> Crawler.DedupTracker
      end

    dedup_tracker_mod.reset()

    {elapsed_us, _} =
      :timer.tc(fn ->
        1..tasks
        |> Enum.map(fn task_id ->
          Task.async(fn ->
            for op_id <- 1..ops do
              dedup_tracker_mod.seen_and_mark("https://example.com/#{task_id}-#{op_id}")
            end
          end)
        end)
        |> Task.await_many(to_timeout(minute: 1))
      end)

    throughput_per_s = div(tasks * ops * 1_000_000, max(elapsed_us, 1))

    IO.puts(
      format([
        [:cyan, :bright, "\n=== Benchmark results ===\n\n", :reset],
        [:faint, "#{tasks} tasks × #{ops} ops: ", :reset],
        [
          "#{format_elapsed_us(elapsed_us)} ",
          :bright,
          "(#{format_readable_size(throughput_per_s)} ops/s)"
        ],
        "\n"
      ])
    )
  end
end
