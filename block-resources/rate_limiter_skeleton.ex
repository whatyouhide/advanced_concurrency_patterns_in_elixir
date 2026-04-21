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

  # Layout of the atomics ref. `:atomics` is 1-indexed.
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
    ref = raise "how to create atomics?"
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
    # The algorithm:
    #
    #   1. Compute the current window id (`div(now_ms, window_ms)`).
    #   2. Read the stored window id. If it doesn't match the current
    #      one, atomically swap it and
    #      reset the count cell to 0, but only if *our* CAS wins,
    #      otherwise another worker already rolled it over.
    #   3. Add 1 and get the count cell and compare the
    #      returned value to `limit`. Under → `:allowed`, over →
    #      `:rate_limited`.
    raise "implement me"
  end

  defp ref do
    :persistent_term.get({__MODULE__, :ref})
  end
end
