defmodule Crawler.Stats do
  @moduledoc """
  Crawler-wide counters.
  """

  @names [:fetched, :errors, :throttled, :blocked, :bytes, :retries]

  @doc """
  Starts... nothing.

  This is just a trick so we can neatly keep this in the supervision tree;
  returning `:ignore` means no process is started and the supervision
  tree is okay with that.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link([] = _opts) do
    ref = :counters.new(length(@names), [:write_concurrency])
    :persistent_term.put({__MODULE__, :ref}, ref)
    :ignore
  end

  @doc false
  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, type: :worker}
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
    :counters.add(ref(), index!(name), delta)
  end

  @doc """
  Current value of counter `name`.
  """
  @spec get(atom()) :: integer()
  def get(name) when name in @names do
    :counters.get(ref(), index!(name))
  end

  @doc """
  All counters as a `%{name => value}` map.
  """
  @spec snapshot() :: %{atom() => integer()}
  def snapshot do
    ref = ref()
    Map.new(@names, fn name -> {name, :counters.get(ref, index!(name))} end)
  end

  @doc """
  Resets every counter to 0.
  """
  @spec reset() :: :ok
  def reset do
    ref = ref()

    Enum.each(@names, fn name ->
      :counters.put(ref, index!(name), 0)
    end)
  end

  defp ref do
    :persistent_term.get({__MODULE__, :ref})
  end

  for {name, index} <- Enum.with_index(@names, 1) do
    defp index!(unquote(name)), do: unquote(index)
  end

  defp index!(name) do
    raise ArgumentError, "unknown stats counter #{inspect(name)}"
  end
end
