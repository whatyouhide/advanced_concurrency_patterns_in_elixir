defmodule Crawler.DedupTracker.Single do
  @moduledoc """
  Tracks the URLs the crawler has already seen.
  """

  use GenServer

  @doc """
  Starts the dedup tracker.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) when is_list(opts) do
    GenServer.start_link(__MODULE__, :no_args, name: __MODULE__)
  end

  @doc """
  Atomically checks whether `url` has been seen.

  Returns `:fresh` the first time and `:seen` on every subsequent call for the same URL.
  """
  @spec seen_and_mark(String.t()) :: :fresh | :seen
  def seen_and_mark(url) when is_binary(url) do
    GenServer.call(__MODULE__, {:seen_and_mark, url})
  end

  @doc """
  Forgets everything.
  """
  @spec reset() :: :ok
  def reset do
    GenServer.call(__MODULE__, :reset)
  end

  # Made public for testing.
  @doc false
  @spec count() :: non_neg_integer()
  def count do
    GenServer.call(__MODULE__, :count)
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
