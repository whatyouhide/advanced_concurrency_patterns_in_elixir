defmodule Crawler.Application do
  use Application

  @impl true
  def start(_type, _args) do
    children = [
      Crawler.DedupTracker,
      Crawler.DedupTracker.Single,
      Crawler.Stats,
      Crawler.RateLimiter,
      {PartitionSupervisor,
       child_spec: Crawler.DedupTracker,
       name: Crawler.DedupPartitions,
       partitions: String.to_integer(System.get_env("CRAWLER_DEDUP_PARTITIONS", "8"))},
      {Registry, keys: :unique, name: Crawler.ControllerRegistry},
      {DynamicSupervisor, name: Crawler.ControllerSupervisor},
      Crawler.Drainer
    ]

    Supervisor.start_link(children, strategy: :one_for_one, name: Crawler.Supervisor)
  end
end
