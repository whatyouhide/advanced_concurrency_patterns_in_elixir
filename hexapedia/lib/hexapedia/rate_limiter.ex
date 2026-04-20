defmodule Hexapedia.RateLimiter do
  @moduledoc """
  Fixed-window rate limiting with `:atomics`. Two layers are available:

    * `check_global/0` — a site-wide limit (default 100 req/s) intended
      as a generous floor, not the limit the training exercises aim at.
    * `check_category/1` — per-category limiter (default 5 req / 10 s)
      that only fires for categories whose behavior profile in
      `Hexapedia.Graph` is `:throttled`.

  Each limiter stores two slots in an `:atomics` ref: index 1 holds the
  current window identifier (a rolled-over epoch-second count), index 2
  holds the request count for that window. Window rollover is performed
  with `compare_exchange/4` to avoid races between concurrent rollovers.

  Refs are stashed in `:persistent_term` so callers never hit a
  GenServer on the hot path.
  """

  use GenServer

  @window_idx 1
  @count_idx 2

  def start_link(_arg \\ nil), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @spec check_global() :: :ok | :rate_limited
  def check_global do
    ref = :persistent_term.get({__MODULE__, :global_ref})
    limit = :persistent_term.get({Hexapedia, :global_rate_limit})
    check(ref, limit, 1)
  end

  @spec check_category(String.t()) :: :ok | :rate_limited
  def check_category(slug) do
    case :persistent_term.get({__MODULE__, :cat_ref, slug}, nil) do
      nil ->
        :ok

      ref ->
        limit = :persistent_term.get({Hexapedia, :category_rate_limit})
        window_s = :persistent_term.get({Hexapedia, :category_rate_window_s})
        check(ref, limit, window_s)
    end
  end

  defp check(ref, limit, window_s) do
    now_window = div(System.system_time(:second), window_s)
    stored = :atomics.get(ref, @window_idx)

    if now_window != stored do
      case :atomics.compare_exchange(ref, @window_idx, stored, now_window) do
        :ok -> :atomics.put(ref, @count_idx, 0)
        _ -> :ok
      end
    end

    count = :atomics.add_get(ref, @count_idx, 1)
    if count <= limit, do: :ok, else: :rate_limited
  end

  @impl true
  def init(:ok) do
    :persistent_term.put({__MODULE__, :global_ref}, :atomics.new(2, signed: false))

    for slug <- Hexapedia.Graph.throttled_categories() do
      :persistent_term.put({__MODULE__, :cat_ref, slug}, :atomics.new(2, signed: false))
    end

    {:ok, %{}}
  end
end
