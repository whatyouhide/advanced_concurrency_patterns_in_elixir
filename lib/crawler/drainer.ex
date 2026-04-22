defmodule Crawler.Drainer do
  @moduledoc """
  Shutdown coordinator. Placed as the *last* child in
  `Crawler.Supervisor`, so on reverse-order shutdown it is the *first*
  to receive the shutdown signal.

  During normal operation this GenServer does nothing. Its only job is
  to own the drain window: on `terminate/2` it asks every live
  controller (via `Crawler.ControllerRegistry`) to drain gracefully,
  then blocks in `terminate/2` until they all report back with
  `{:drained, slug}` or a deadline hits.

  Because the parent supervisor cannot proceed to stop its other
  children until `terminate/2` returns, the rest of the tree stays
  alive throughout the drain.

  Inspired by `Broadway.Topology.Terminator`.
  """

  use GenServer

  require Logger

  @default_drain_timeout_ms 8_000

  @doc false
  def start_link(opts) when is_list(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    GenServer.start_link(__MODULE__, opts, name: name)
  end

  @doc false
  def child_spec(opts) do
    timeout = Keyword.get(opts, :drain_timeout_ms, @default_drain_timeout_ms)

    %{
      id: __MODULE__,
      start: {__MODULE__, :start_link, [opts]},
      shutdown: timeout + 2_000,
      type: :worker
    }
  end

  @impl GenServer
  def init(opts) do
    Process.flag(:trap_exit, true)
    timeout = Keyword.get(opts, :drain_timeout_ms, @default_drain_timeout_ms)
    {:ok, %{drain_timeout_ms: timeout}}
  end

  # Swallow anything that lands in the mailbox during normal operation
  # (trapped EXITs from linked processes we never link to, stray casts,
  # etc.). The interesting behavior is in terminate/2.
  @impl GenServer
  def handle_info(_msg, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_reason, state) do
    case active_controllers() do
      [] ->
        :ok

      controllers ->
        Logger.info("drainer: draining #{length(controllers)} controller(s)")
        drain_all(controllers, state.drain_timeout_ms)
    end
  end

  defp active_controllers do
    if Process.whereis(Crawler.ControllerRegistry) do
      match_spec = [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}]
      Registry.select(Crawler.ControllerRegistry, match_spec)
    else
      []
    end
  end

  defp drain_all(controllers, timeout_ms) do
    pending = MapSet.new(controllers, fn {slug, _pid} -> slug end)

    for {_slug, pid} <- controllers do
      Crawler.Controller.drain(pid, self())
    end

    deadline = System.monotonic_time(:millisecond) + timeout_ms
    wait_for_drains(pending, deadline)
  end

  defp wait_for_drains(pending, deadline) do
    cond do
      MapSet.size(pending) == 0 ->
        :ok

      System.monotonic_time(:millisecond) >= deadline ->
        Logger.warning(
          "drainer: timeout with #{MapSet.size(pending)} controller(s) still draining: " <>
            inspect(MapSet.to_list(pending))
        )

        :ok

      true ->
        remaining = max(0, deadline - System.monotonic_time(:millisecond))

        receive do
          {:drained, slug} ->
            wait_for_drains(MapSet.delete(pending, slug), deadline)
        after
          remaining ->
            Logger.warning(
              "drainer: timeout with #{MapSet.size(pending)} controller(s) still draining: " <>
                inspect(MapSet.to_list(pending))
            )

            :ok
        end
    end
  end
end
