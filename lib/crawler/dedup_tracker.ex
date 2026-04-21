defmodule Crawler.DedupTracker do
  @moduledoc """
  Tracks the URLs the crawler has already seen.
  """

  use GenServer

  @partition_supervisor Crawler.DedupPartitions

  @doc """
  Starts the dedup tracker.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) when is_list(opts) do
    GenServer.start_link(__MODULE__, :no_args)
  end

  @doc """
  Atomically checks whether `url` has been seen.

  Returns `:fresh` the first time and `:seen` on every subsequent call for the same URL.
  """
  @spec seen_and_mark(String.t()) :: :fresh | :seen
  def seen_and_mark(url) when is_binary(url) do
    GenServer.call(
      {:via, PartitionSupervisor, {@partition_supervisor, url}},
      {:seen_and_mark, url}
    )
  end

  @doc """
  Forgets everything.
  """
  @spec reset() :: :ok
  def reset do
    partitions = PartitionSupervisor.partitions(@partition_supervisor)

    Enum.each(0..(partitions - 1), fn i ->
      GenServer.call({:via, PartitionSupervisor, {@partition_supervisor, i}}, :reset)
    end)
  end

  # Made public for testing.
  @doc false
  @spec count() :: non_neg_integer()
  def count do
    partitions = PartitionSupervisor.partitions(@partition_supervisor)

    Enum.sum_by(0..(partitions - 1), fn i ->
      GenServer.call({:via, PartitionSupervisor, {@partition_supervisor, i}}, :count)
    end)
  end

  ## GenServer callbacks

  @impl GenServer
  def init(:no_args) do
    {:ok, _state = MapSet.new()}
  end

  @impl GenServer
  def handle_call({:seen_and_mark, url}, _from, seen) do
    if url in seen do
      {:reply, :seen, seen}
    else
      {:reply, :fresh, MapSet.put(seen, url)}
    end
  end

  def handle_call(:count, _from, seen) do
    {:reply, MapSet.size(seen), seen}
  end

  def handle_call(:reset, _from, _seen) do
    {:reply, :ok, MapSet.new()}
  end
end
