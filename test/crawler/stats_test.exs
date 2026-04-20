defmodule Crawler.StatsTest do
  use ExUnit.Case, async: false

  alias Crawler.Stats

  setup do
    Stats.reset()
    :ok
  end

  test "snapshot/0 starts every counter at 0" do
    assert Stats.snapshot() == %{
             fetched: 0,
             errors: 0,
             throttled: 0,
             blocked: 0,
             bytes: 0,
             retries: 0
           }
  end

  test "incr/1 bumps by 1 by default" do
    Stats.incr(:fetched)
    Stats.incr(:fetched)
    assert Stats.get(:fetched) == 2
  end

  test "incr/2 bumps by the given delta" do
    Stats.incr(:bytes, 1024)
    Stats.incr(:bytes, 512)
    assert Stats.get(:bytes) == 1536
  end

  test "incr/2 accepts negative deltas" do
    Stats.incr(:retries, 5)
    Stats.incr(:retries, -2)
    assert Stats.get(:retries) == 3
  end

  test "counters are independent of each other" do
    Stats.incr(:fetched, 10)
    Stats.incr(:errors, 3)

    assert Stats.get(:fetched) == 10
    assert Stats.get(:errors) == 3
    assert Stats.get(:throttled) == 0
  end

  test "snapshot/0 reflects the latest values" do
    Stats.incr(:fetched, 7)
    Stats.incr(:blocked, 2)

    assert Stats.snapshot() == %{
             fetched: 7,
             errors: 0,
             throttled: 0,
             blocked: 2,
             bytes: 0,
             retries: 0
           }
  end

  test "reset/0 zeroes every counter" do
    Enum.each(Stats.names(), &Stats.incr(&1, 42))
    Stats.reset()

    for name <- Stats.names() do
      assert Stats.get(name) == 0
    end
  end

  test "incr/2 with an unknown counter raises a FunctionClauseError" do
    assert_raise FunctionClauseError, fn -> Stats.incr(:nope) end
  end

  test "get/1 with an unknown counter raises a FunctionClauseError" do
    assert_raise FunctionClauseError, fn -> Stats.get(:nope) end
  end

  test "concurrent increments are all applied" do
    tasks =
      for _ <- 1..50 do
        Task.async(fn -> Enum.each(1..20, fn _ -> Stats.incr(:fetched) end) end)
      end

    Task.await_many(tasks)

    # incr/2 is a cast; wait for the mailbox to drain before asserting.
    _ = Stats.snapshot()
    assert Stats.get(:fetched) == 50 * 20
  end
end
