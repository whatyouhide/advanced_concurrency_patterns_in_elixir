defmodule Mix.Tasks.Bench.Counting do
  @moduledoc """
  Runs benchmarks for ETS, `:counters`, and `:atomics`.
  """

  use Mix.Task

  @shortdoc "Benchmark counting mechanisms"

  @requirements ["app.start"]
  @increments_per_writer 10_000

  @impl Mix.Task
  def run(_argv) do
    num_writers = System.schedulers_online() * 4

    # ETS table
    ets_table = :ets.new(:bench_ets, [:public, :set, write_concurrency: true])
    :ets.insert(ets_table, {:counter, 0})

    # :atomics array (1 cell)
    atomics_ref = :atomics.new(1, signed: false)

    # :counters with :atomics option (default — sequentially consistent)
    counters_atomic_ref = :counters.new(1, [:atomics])

    # :counters with :write_concurrency option (decentralized)
    counters_wc_ref = :counters.new(1, [:write_concurrency])

    # Each benchmarked function resets first.
    Benchee.run(
      %{
        "ETS update_counter" => fn ->
          :ets.update_counter(ets_table, :counter, {2, 0})
          run_concurrent(num_writers, fn -> :ets.update_counter(ets_table, :counter, 1) end)
        end,
        ":atomics" => fn ->
          :atomics.put(atomics_ref, 1, 0)
          run_concurrent(num_writers, fn -> :atomics.add(atomics_ref, 1, 1) end)
        end,
        ":counters (atomics)" => fn ->
          :counters.put(counters_atomic_ref, 1, 0)
          run_concurrent(num_writers, fn -> :counters.add(counters_atomic_ref, 1, 1) end)
        end,
        ":counters (write_concurrency)" => fn ->
          :counters.put(counters_wc_ref, 1, 0)
          run_concurrent(num_writers, fn -> :counters.add(counters_wc_ref, 1, 1) end)
        end
      },
      time: 5,
      warmup: 2,
      memory_time: 2,
      formatters: [Benchee.Formatters.Console]
    )
  end

  # Spawn N writers, each doing `increments_per_writer` increments, wait for all to finish.
  defp run_concurrent(num_writers, increment_fn) do
    writer_tasks =
      for _ <- 1..num_writers do
        Task.async(fn ->
          for _ <- 1..@increments_per_writer, do: increment_fn.()
        end)
      end

    Task.await_many(writer_tasks)
  end
end
