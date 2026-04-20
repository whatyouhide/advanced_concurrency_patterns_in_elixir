defmodule Crawler.Stats do
  @moduledoc """
  Crawler-wide counters.

  Backed by a single GenServer: every increment is a cast and every
  read is a call.
  """

  use GenServer

  @names [:fetched, :errors, :throttled, :blocked, :bytes, :retries]
  @empty_state Map.new(@names, &{&1, 0})

  @doc """
  Starts the stats server.
  """
  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link([] = _opts) do
    GenServer.start_link(__MODULE__, :no_args, name: __MODULE__)
  end

  @doc """
  Names of all tracked counters.
  """
  @spec names() :: [atom()]
  def names, do: @names

  @doc """
  Increments counter `name` by `delta` (default 1).
  """
  @spec incr(atom(), integer()) :: :ok
  def incr(name, delta \\ 1) when name in @names and is_integer(delta) do
    GenServer.cast(__MODULE__, {:incr, name, delta})
  end

  @doc """
  Current value of counter `name`.
  """
  @spec get(atom()) :: integer()
  def get(name) when name in @names do
    GenServer.call(__MODULE__, {:get, name})
  end

  @doc """
  All counters as a `%{name => value}` map.
  """
  @spec snapshot() :: %{atom() => integer()}
  def snapshot do
    GenServer.call(__MODULE__, :snapshot)
  end

  @doc """
  Resets every counter to 0.
  """
  @spec reset() :: :ok
  def reset do
    GenServer.call(__MODULE__, :reset)
  end

  ## GenServer callbacks

  @impl GenServer
  def init(:no_args) do
    {:ok, @empty_state}
  end

  @impl GenServer
  def handle_cast({:incr, name, delta}, counters) do
    {:noreply, Map.update!(counters, name, &(&1 + delta))}
  end

  @impl GenServer
  def handle_call({:get, name}, _from, counters) do
    {:reply, Map.fetch!(counters, name), counters}
  end

  def handle_call(:snapshot, _from, counters) do
    {:reply, counters, counters}
  end

  def handle_call(:reset, _from, _counters) do
    {:reply, :ok, @empty_state}
  end
end
