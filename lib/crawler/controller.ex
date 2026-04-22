defmodule Crawler.Controller do
  @moduledoc """
  Per-category crawl controller, modelled as a `:gen_statem`.

  The controller owns the per-category fetch queue and the politeness/backoff
  policy for that category.

  Importantly, the controller **does not fetch**. It decides *when* a
  URL should be dispatched, then spawns a short-lived Task that fetches
  it, and transitions state based on the result.

  ## States

  | State         | Meaning                                                       |
  | ------------- | ------------------------------------------------------------- |
  | `:active`     | Normal. Dispatch URLs with `@active_interval` ms between them |
  | `:throttled`  | Saw a 429. Pause for `@throttled_recover_ms`, then try again  |
  | `:suspended`  | Hit too many 503s. Exponential backoff via generic timeout    |

  ## Timeouts (the three flavors)

    * **Event timeout** (`{:timeout, ms, payload}`) — used in `:active`
      to detect "nobody asked me to crawl anything for a while, shut
      down." Any event resets it.
    * **State timeout** (`{:state_timeout, ms, payload}`) — used in
      `:throttled` for the Retry-After period, and as the inter-dispatch
      pacer in `:active`. Reset on state change, not on every event.
    * **Generic timeout** (`{{:timeout, name}, ms, payload}`) — used in
      `:suspended` for the backoff window. Named, survives state
      changes, must be canceled explicitly.

  ## Messages received

    * `cast {:request, url}` — the session asks us to crawl this URL.
    * `info {:fetch_result, url, result}` — a dispatched Task reporting
      back.

  ## Messages sent

    * To the `reply_to` pid: `{:crawl_result, slug, url, result}` for
      every URL the session asked us to crawl.

  """

  @behaviour :gen_statem

  alias Crawler.{HTTP, RateLimiter}

  require Logger

  @registry Crawler.ControllerRegistry
  @sup Crawler.ControllerSupervisor
  @active_interval_ms 100
  @throttled_recover_ms 2_000
  @idle_shutdown_ms 10_000
  @initial_backoff_ms 500
  @max_backoff_ms 30_000
  @suspend_threshold 3
  @rate_limit 50
  @rate_window_ms 1_000

  # gen_statem "data"
  defstruct [
    :slug,
    :reply_to,
    :queue,
    :monitor_refs,
    consecutive_errors: 0,
    inflight: 0,
    backoff_ms: @initial_backoff_ms,
    drain_notifier: nil
  ]

  # ========================
  # Public API
  # ========================

  @doc """
  Starts a controller under `Crawler.ControllerSupervisor`. This is idempotent:
  if a controller for this slug already exists, returns its PID.
  """
  @spec ensure_started(String.t(), pid()) :: {:ok, pid()}
  def ensure_started(slug, reply_to) when is_binary(slug) and is_pid(reply_to) do
    case Registry.lookup(@registry, slug) do
      [{pid, _}] ->
        {:ok, pid}

      [] ->
        spec = {__MODULE__, slug: slug, reply_to: reply_to}

        case DynamicSupervisor.start_child(@sup, spec) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
        end
    end
  end

  @doc """
  Asks the controller for the given `slug` to crawl `url` *at some point*.
  Fire and forget: the eventual result comes back as
  `{:crawl_result, slug, url, result}` to the PID that started the
  controller.
  """
  @spec request(String.t(), String.t()) :: :ok
  def request(slug, url) when is_binary(slug) and is_binary(url) do
    :gen_statem.cast(via(slug), {:request, url})
  end

  @doc """
  Asks the controller to drain

  "Draining" means:

    * rejecting every queued URL as `:shutdown`
    * letting in-flight fetches complete naturally
    * once `inflight == 0`, sending `{:drained, slug}` to `reply_to`
    * stopping

  Used during supervision-tree shutdown.
  """
  @spec drain(pid(), pid()) :: :ok
  def drain(pid, reply_to) when is_pid(pid) and is_pid(reply_to) do
    :gen_statem.cast(pid, {:drain, reply_to})
  end

  # Made public for testing and debugging.
  @doc false
  @spec get_state(String.t()) :: atom()
  def get_state(slug) do
    :sys.get_state(via(slug))
  end

  @doc """
  Child specification.
  """
  @spec child_spec(keyword()) :: map()
  def child_spec(opts) when is_list(opts) do
    %{
      id: {__MODULE__, Keyword.fetch!(opts, :slug)},
      start: {__MODULE__, :start_link, [opts]},
      restart: :transient,
      shutdown: 5_000,
      type: :worker
    }
  end

  @doc """
  Starts the controller.
  """
  def start_link(opts) do
    slug = Keyword.fetch!(opts, :slug)
    :gen_statem.start_link(via(slug), __MODULE__, opts, _gen_statem_opts = [])
  end

  defp via(slug), do: {:via, Registry, {Crawler.ControllerRegistry, slug}}

  ## gen_statem callbacks

  @impl :gen_statem
  def callback_mode do
    [:state_functions, :state_enter]
  end

  @impl :gen_statem
  def init(opts) do
    Process.flag(:trap_exit, true)

    slug = Keyword.fetch!(opts, :slug)
    reply_to = Keyword.fetch!(opts, :reply_to)

    data = %__MODULE__{slug: slug, reply_to: reply_to, queue: :queue.new(), monitor_refs: %{}}
    {:ok, :active, data}
  end

  ## State: :active

  def active(event_type, event_info, data)

  def active(:enter, _previous_state, %__MODULE__{} = data) do
    Logger.debug("controller[#{data.slug}]: -> active (queue=#{:queue.len(data.queue)})")

    data = %{data | consecutive_errors: 0, backoff_ms: @initial_backoff_ms}

    actions =
      if :queue.is_empty(data.queue) do
        [{:timeout, @idle_shutdown_ms, :idle}]
      else
        [{:timeout, @idle_shutdown_ms, :idle}, {:state_timeout, 0, :dispatch}]
      end

    {:keep_state, data, actions}
  end

  # Queue request.
  def active(:cast, {:request, url}, %__MODULE__{} = data) do
    data = update_in(data.queue, &:queue.in(url, &1))
    {:keep_state, data, [{:next_event, :internal, :dispatch}]}
  end

  # Drainer asked us to drain. Remember who to notify and transition.
  def active(:cast, {:drain, notifier}, %__MODULE__{} = data) do
    {:next_state, :draining, %{data | drain_notifier: notifier}}
  end

  # We've been in the "active" state for enough, fire the next request.
  def active(type, :dispatch, %__MODULE__{} = data) when type in [:internal, :state_timeout] do
    case :queue.out(data.queue) do
      {:empty, _rest} ->
        {:keep_state_and_data, [{:timeout, @idle_shutdown_ms, :idle}]}

      {{:value, url}, rest} ->
        monitor_ref = spawn_fetch(url)

        data = put_in(data.queue, rest)
        data = update_in(data.inflight, &(&1 + 1))
        data = put_in(data.monitor_refs[monitor_ref], url)

        actions = [{:state_timeout, @active_interval_ms, :dispatch}]
        {:keep_state, data, actions}
    end
  end

  # Our idleness timeout: this controller has been inactive for long enough,
  # let's shut it down if there are no requests in flight. If there are,
  # we (sort of recursively) need to schedule the next idle timeout.
  def active(:timeout, :idle, %__MODULE__{} = data) do
    if data.inflight == 0 and :queue.is_empty(data.queue) do
      Logger.debug("controller[#{data.slug}]: idle, stopping")
      {:stop, :normal, data}
    else
      {:keep_state_and_data, [{:timeout, @idle_shutdown_ms, :idle}]}
    end
  end

  # The global rate limiter refused this request. Re-queue the URL and
  # treat it like a 429: slide into :throttled and try again after the
  # recovery window.
  def active(:info, {:fetch_result, url, :rate_limited}, %__MODULE__{} = data) do
    data = update_in(data.queue, &:queue.in(url, &1))
    data = demonitor_for_url(data, url)
    data = update_in(data.inflight, &(&1 - 1))
    {:next_state, :throttled, data}
  end

  # A request returned a result.
  def active(:info, {:fetch_result, url, result}, %__MODULE__{} = data) do
    forward_result(data, url, result)
    data = demonitor_for_url(data, url)
    data = update_in(data.inflight, &(&1 - 1))

    case classify(result) do
      # Reset consecutive errors.
      :ok ->
        {:keep_state, put_in(data.consecutive_errors, 0)}

      :throttle ->
        {:next_state, :throttled, data}

      :error ->
        bump_errors_or_suspend(data)
    end
  end

  def active(:info, {:DOWN, ref, _, _, _}, %__MODULE__{} = data) do
    case pop_in(data.monitor_refs[ref]) do
      {nil, data} ->
        {:keep_state, data}

      {url, data} ->
        forward_result(data, url, {:error, %RuntimeError{message: "task exited"}})
        data = update_in(data.inflight, &(&1 - 1))
        bump_errors_or_suspend(data)
    end
  end

  ## State: :throttled

  def throttled(event_type, event_info, data)

  # When entering this state, set up a timeout so that we can go back to the "active"
  # state once enough time has elapsed.
  def throttled(:enter, _previous_state, %__MODULE__{} = data) do
    Logger.debug("controller[#{data.slug}]: -> throttled (queue=#{:queue.len(data.queue)})")
    {:keep_state_and_data, [{:state_timeout, @throttled_recover_ms, :recover}]}
  end

  def throttled(:state_timeout, :recover, data) do
    {:next_state, :active, data}
  end

  # We got another request but we're throttled -> queue the request for when we're back
  # to being active.
  def throttled(:cast, {:request, url}, %__MODULE__{} = data) do
    {:keep_state, update_in(data.queue, &:queue.in(url, &1))}
  end

  def throttled(:cast, {:drain, notifier}, %__MODULE__{} = data) do
    {:next_state, :draining, %{data | drain_notifier: notifier}}
  end

  # A late-arriving rate-limit bounce. Re-queue and wait for recovery.
  def throttled(:info, {:fetch_result, url, :rate_limited}, %__MODULE__{} = data) do
    data = update_in(data.queue, &:queue.in(url, &1))
    data = demonitor_for_url(data, url)
    {:keep_state, update_in(data.inflight, &(&1 - 1))}
  end

  # Late-arriving results from requests dispatched before we throttled.
  # We need to still forward these to the reply_to PID, but we cannot take
  # on any other request for now (as we're throttled!).
  def throttled(:info, {:fetch_result, url, result}, %__MODULE__{} = data) do
    forward_result(data, url, result)
    data = demonitor_for_url(data, url)
    {:keep_state, update_in(data.inflight, &(&1 - 1))}
  end

  def throttled(:info, {:DOWN, ref, _, _, _}, %__MODULE__{} = data) do
    case pop_in(data.monitor_refs[ref]) do
      {nil, data} ->
        {:keep_state, data}

      {url, data} ->
        forward_result(data, url, {:error, %RuntimeError{message: "task exited"}})
        {:keep_state, update_in(data.inflight, &(&1 - 1))}
    end
  end

  ## State: :suspended

  def suspended(event_type, event_info, data)

  # We got suspended :(. We'll need to schedule a probe that fires after a timeout
  # (with exponential backoff).
  def suspended(:enter, _previous_state, %__MODULE__{} = data) do
    Logger.debug("controller[#{data.slug}]: -> suspended (backoff=#{data.backoff_ms}ms)")

    actions = [{{:timeout, :probe}, data.backoff_ms, :probe}]
    data = put_in(data.backoff_ms, min(data.backoff_ms * 2, @max_backoff_ms))

    {:keep_state, data, actions}
  end

  # Let's try to get active again!
  def suspended({:timeout, :probe}, :probe, data) do
    {:next_state, :active, data}
  end

  # We got a request in the suspended state, so we can't do anything about it right now.
  # We need to queue it.
  def suspended(:cast, {:request, url}, %__MODULE__{} = data) do
    {:keep_state, update_in(data.queue, &:queue.in(url, &1))}
  end

  def suspended(:cast, {:drain, notifier}, %__MODULE__{} = data) do
    {:next_state, :draining, %{data | drain_notifier: notifier}}
  end

  # A late-arriving rate-limit bounce. Re-queue and wait for the probe.
  def suspended(:info, {:fetch_result, url, :rate_limited}, %__MODULE__{} = data) do
    data = update_in(data.queue, &:queue.in(url, &1))
    data = demonitor_for_url(data, url)
    {:keep_state, update_in(data.inflight, &(&1 - 1))}
  end

  # Late-arriving results from requests dispatched before we suspended.
  # We need to still forward these to the reply_to PID, but we cannot take
  # on any other request for now (as we're suspended!).
  def suspended(:info, {:fetch_result, url, result}, %__MODULE__{} = data) do
    forward_result(data, url, result)
    data = demonitor_for_url(data, url)
    {:keep_state, update_in(data.inflight, &(&1 - 1))}
  end

  def suspended(:info, {:DOWN, ref, _, _, _}, %__MODULE__{} = data) do
    case pop_in(data.monitor_refs[ref]) do
      {nil, data} ->
        {:keep_state, data}

      {url, data} ->
        forward_result(data, url, {:error, %RuntimeError{message: "task exited"}})
        {:keep_state, update_in(data.inflight, &(&1 - 1))}
    end
  end

  ## State: :draining

  def draining(event_type, event_info, data)

  # On entry: flush the queue immediately (we refuse to fetch anything
  # new), then either stop (if nothing is in flight) or wait for
  # outstanding Tasks to report back.
  def draining(:enter, _previous_state, %__MODULE__{} = data) do
    Logger.debug(
      "controller[#{data.slug}]: -> draining (queue=#{:queue.len(data.queue)}, inflight=#{data.inflight})"
    )

    for url <- :queue.to_list(data.queue) do
      forward_result(data, url, :shutdown)
    end

    data = put_in(data.queue, :queue.new())
    finish_if_drained(data)
  end

  # New requests while draining are refused — synthesize :shutdown so
  # the session's inflight counter decrements.
  def draining(:cast, {:request, url}, %__MODULE__{} = data) do
    forward_result(data, url, :shutdown)
    :keep_state_and_data
  end

  # Already draining; ignore repeat drain casts.
  def draining(:cast, {:drain, _notifier}, _data) do
    :keep_state_and_data
  end

  # In-flight task was rate-limited. No re-queue while draining, just
  # count it toward the drain.
  def draining(:info, {:fetch_result, url, :rate_limited}, %__MODULE__{} = data) do
    forward_result(data, url, :shutdown)
    data = demonitor_for_url(data, url)
    data = update_in(data.inflight, &(&1 - 1))
    finish_if_drained(data)
  end

  # Real result from an in-flight task: forward as usual, count toward drain.
  def draining(:info, {:fetch_result, url, result}, %__MODULE__{} = data) do
    forward_result(data, url, result)
    data = demonitor_for_url(data, url)
    data = update_in(data.inflight, &(&1 - 1))
    finish_if_drained(data)
  end

  def draining(:info, {:DOWN, ref, _, _, _}, %__MODULE__{} = data) do
    case pop_in(data.monitor_refs[ref]) do
      {nil, data} ->
        {:keep_state, data}

      {url, data} ->
        forward_result(data, url, {:error, %RuntimeError{message: "task exited"}})
        data = update_in(data.inflight, &(&1 - 1))
        finish_if_drained(data)
    end
  end

  # Swallow leftover generic timeouts from :suspended (generic timeouts
  # survive state changes).
  def draining({:timeout, :probe}, :probe, _data) do
    :keep_state_and_data
  end

  ## Shutdown

  # On shutdown, forward every URL this controller was responsible for
  # back to the session as `:shutdown`. Two sources:
  #
  #   * queued URLs we never got to dispatch
  #   * in-flight URLs whose tasks are still running: their
  #     `:fetch_result` messages will hit our dead mailbox and be lost,
  #     so we have to synthesize a result for them up front.
  #
  # Without this, the session's `inflight` counter would never reach 0
  # and `crawl/2` would hang until its internal 60s timeout.
  @impl :gen_statem
  def terminate(reason, state, %__MODULE__{} = data) do
    queued = :queue.len(data.queue)
    inflight = map_size(data.monitor_refs)

    Logger.info(
      "controller[#{data.slug}]: terminate (reason=#{inspect(reason)}, state=#{state}, " <>
        "queued=#{queued}, inflight=#{inflight})"
    )

    for url <- :queue.to_list(data.queue) do
      forward_result(data, url, :shutdown)
    end

    for url <- Map.values(data.monitor_refs) do
      forward_result(data, url, :shutdown)
    end

    :ok
  end

  ## Helpers

  defp forward_result(%__MODULE__{reply_to: pid, slug: slug}, url, result) do
    send(pid, {:crawl_result, slug, url, result})
    :ok
  end

  defp demonitor_for_url(%__MODULE__{} = data, url) do
    case Enum.find(data.monitor_refs, &match?({_, ^url}, &1)) do
      {ref, _url} ->
        Process.demonitor(ref, [:flush])
        update_in(data.monitor_refs, &Map.delete(&1, ref))

      nil ->
        data
    end
  end

  defp notify_drained(%__MODULE__{drain_notifier: pid, slug: slug}) when is_pid(pid) do
    send(pid, {:drained, slug})
  end

  defp notify_drained(_), do: :ok

  defp finish_if_drained(%__MODULE__{inflight: 0} = data) do
    notify_drained(data)
    {:stop, :normal, data}
  end

  defp finish_if_drained(%__MODULE__{} = data) do
    {:keep_state, data}
  end

  defp bump_errors_or_suspend(%__MODULE__{} = data) do
    data = update_in(data.consecutive_errors, &(&1 + 1))

    if data.consecutive_errors >= @suspend_threshold do
      {:next_state, :suspended, data}
    else
      {:keep_state, data}
    end
  end

  # Classify a fetch result into a control signal for state transitions.
  defp classify({:ok, _body}), do: :ok
  defp classify({:http_error, 429}), do: :throttle
  defp classify({:http_error, status}) when status in 500..599, do: :error
  defp classify({:http_error, _status}), do: :ok
  defp classify({:error, _reason}), do: :error

  defp spawn_fetch(url) do
    parent = self()

    {:ok, pid} =
      Task.start(fn ->
        result =
          case RateLimiter.take_with(@rate_limit, @rate_window_ms) do
            :rate_limited ->
              :rate_limited

            :allowed ->
              case HTTP.fetch(url) do
                {:ok, %{status: status, body: body}} when status in 200..299 -> {:ok, body}
                {:ok, %{status: status}} -> {:http_error, status}
                {:error, exception} -> {:error, exception}
              end
          end

        send(parent, {:fetch_result, url, result})
      end)

    Process.monitor(pid)
  end
end
