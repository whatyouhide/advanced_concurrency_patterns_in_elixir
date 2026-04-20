defmodule Hexapedia.ContentGenerator do
  @moduledoc """
  Deterministic filler-text generator. Given the same slug you always get
  the same body — useful for attendees comparing crawls.
  """

  @paragraphs [
    "The concept traces its lineage to the earliest days of Erlang/OTP, where the demands of carrier-grade telephony pushed a small team toward a handful of unusually opinionated primitives.",
    "In everyday Elixir practice the idea shows up whenever a system has to coordinate work across many independent processes without introducing a single point of contention.",
    "Implementations vary considerably between teams, but the canonical form tends to favor explicit message flow over shared mutable state, even at the cost of a few extra allocations.",
    "Community practitioners continue to debate the precise boundary between this pattern and its neighbors, and the literature is correspondingly fragmented.",
    "Benchmarks under representative workloads have shown that the overhead is typically dominated by scheduling decisions rather than by the abstraction itself.",
    "Novice readers occasionally confuse this with a superficially similar idea from the Ruby or Go worlds; the resemblance is aesthetic rather than structural.",
    "Production deployments frequently layer a supervision strategy on top, trading a small amount of memory for dramatically better fault-isolation properties.",
    "The reference implementation ships inside the standard library and is considered stable, though occasional refinements land with minor releases of OTP.",
    "Testing strategies generally rely on property-based approaches, because exhaustively enumerating interleavings quickly becomes intractable for realistic process topologies.",
    "Historical notes suggest the naming convention was chosen to echo earlier work on actor systems, though the semantics diverge in several practically important ways."
  ]

  @paragraphs_count length(@paragraphs)

  @doc """
  Returns an HTML body (3–5 `<p>` tags) deterministically derived from the slug.
  """
  def body(slug) do
    h = :erlang.phash2(slug)
    count = 3 + rem(h, 3)

    0..(count - 1)
    |> Enum.map_join("\n", fn i ->
      idx = rem(:erlang.phash2({slug, i}), @paragraphs_count)
      "<p>#{Enum.at(@paragraphs, idx)}</p>"
    end)
  end
end
