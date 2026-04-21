defmodule Crawler.RateLimiter do
  @moduledoc """
  Global outbound rate limiter backed by `:atomics`.

  Two cells in a single atomics ref:

    * index 1 — current window identifier (`div(now_ms, window_ms)`)
    * index 2 — request count within that window

  `take_with/2` atomically increments the counter for the current
  window and returns `:allowed` if we're under the limit,
  `:rate_limited` otherwise. Window rollover is race-safe via
  `compare_exchange/4`.

  ## Why `:atomics`, not `:counters`?

  `:counters` reads may be slightly stale — that's fatal for rate
  limiting, where a stale read means we let too many requests through.
  `:atomics` operations are linearizable: `add_get/3` returns the
  exact count that includes our own increment.

  The cost is per-request contention on a single 64-bit cell across
  every worker. At the scale a training crawler runs at (hundreds of
  calls per second) that's nothing.
  """

  @window_idx 1
  @count_idx 2

  @doc """
  Starts... nothing.

  This is just a trick so we can neatly keep this in the supervision tree;
  returning `:ignore` means no process is started and the supervision
  tree is okay with that.
  """
  @spec start_link(keyword()) :: :ignore
  def start_link([] = _opts) do
    ref = :atomics.new(2, signed: false)
    :persistent_term.put({__MODULE__, :ref}, ref)
    :ignore
  end

  @doc false
  def child_spec(opts) do
    %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, type: :worker}
  end

  @doc """
  Tries to take a request slot in the current window.
  """
  @spec take_with(pos_integer(), pos_integer()) :: :allowed | :rate_limited
  def take_with(limit, window_ms)
      when is_integer(limit) and limit > 0 and is_integer(window_ms) and window_ms > 0 do
    ref = ref()
    now_window = div(System.system_time(:millisecond), window_ms)

    # What's the current rate-limiter window.
    stored_window = :atomics.get(ref, @window_idx)

    # If we're past the old window, atomically switch to the new window (concurrency safe)
    # and reset the counter to 0.
    if now_window != stored_window and
         :atomics.compare_exchange(ref, @window_idx, stored_window, now_window) == :ok do
      :atomics.put(ref, @count_idx, 0)
    end

    case :atomics.add_get(ref, @count_idx, 1) do
      current_count when current_count <= limit -> :allowed
      _other -> :rate_limited
    end
  end

  defp ref do
    :persistent_term.get({__MODULE__, :ref})
  end
end
