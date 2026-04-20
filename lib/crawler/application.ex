defmodule Crawler.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Crawler.DedupTracker,
      Crawler.Stats
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Crawler.Supervisor)
  end
end
