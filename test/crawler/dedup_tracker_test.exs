defmodule Crawler.DedupTrackerTest do
  use ExUnit.Case, async: false

  @tracker Crawler.DedupTracker

  setup do
    @tracker.reset()
    :ok
  end

  test "seen_and_mark/1 returns :fresh the first time, :seen thereafter" do
    assert @tracker.seen_and_mark("http://x/a") == :fresh
    assert @tracker.seen_and_mark("http://x/a") == :seen
    assert @tracker.seen_and_mark("http://x/b") == :fresh
  end

  test "count/0 reflects the number of unique URLs seen" do
    Enum.each(1..100, &@tracker.seen_and_mark("http://x/#{&1}"))

    # Same URLs again: should not change the count.
    Enum.each(1..100, &@tracker.seen_and_mark("http://x/#{&1}"))

    assert @tracker.count() == 100
  end

  test "reset/0 clears every partition" do
    Enum.each(1..10, &@tracker.seen_and_mark("http://x/#{&1}"))
    assert @tracker.count() == 10

    @tracker.reset()
    assert @tracker.count() == 0
  end
end
