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

  @switches [tasks: :integer, ops: :integer]
  @default_tasks 64
  @default_ops_per_task 5000

  @impl Mix.Task
  def run(argv) do
    {opts, _args} = OptionParser.parse!(argv, strict: @switches)

    Mix.Task.run("app.start")

    run(
      Keyword.get(opts, :tasks, @default_tasks),
      Keyword.get(opts, :ops, @default_ops_per_task)
    )
  end

  defp run(tasks, ops) do
    Crawler.DedupTracker.reset()

    {elapsed_us, _} =
      :timer.tc(fn ->
        1..tasks
        |> Enum.map(fn task_id ->
          Task.async(fn ->
            for op_id <- 1..ops do
              Crawler.DedupTracker.seen_and_mark("https://example.com/#{task_id}-#{op_id}")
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
