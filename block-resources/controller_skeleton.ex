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
    * `info {:DOWN, ref, :process, pid, reason}` — a dispatched Task
      died before reporting a result.

  ## Messages sent

    * To the `reply_to` pid: `{:crawl_result, slug, url, result}` for
      every URL the session asked us to crawl.

  """

  @behaviour :gen_statem

  alias Crawler.HTTP

  require Logger

  @registry Crawler.ControllerRegistry
  @sup Crawler.ControllerSupervisor
  @active_interval_ms 100
  @throttled_recover_ms 3_000
  @idle_shutdown_ms 15_000
  @initial_backoff_ms 1_000
  @max_backoff_ms 30_000
  @suspend_threshold 3

  # gen_statem "data"
  defstruct [
    :slug,
    :reply_to,
    :queue,
    :monitor_refs,
    consecutive_errors: 0,
    inflight: 0,
    backoff_ms: @initial_backoff_ms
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
    raise "not implemented yet"
  end

  @impl :gen_statem
  def init(opts) do
    slug = Keyword.fetch!(opts, :slug)
    reply_to = Keyword.fetch!(opts, :reply_to)

    data = %__MODULE__{slug: slug, reply_to: reply_to, queue: :queue.new(), monitor_refs: %{}}

    raise "what state should we start in?"
  end

  ## State: :active

  def active(event_type, event_info, data)

  # Example: the shape you want for handling a dispatched Task that crashed
  # before sending us a `:fetch_result`. We look up which URL that monitor
  # ref belonged to, synthesize an error result for the session, decrement
  # inflight, and feed the failure into the error ratchet (which may suspend
  # us if it pushes us over the threshold).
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
    raise "implement me"
  end

  def throttled(:state_timeout, :recover, _data) do
    raise "implement me"
  end

  # We got another request but we're throttled -> queue the request for when we're back
  # to being active.
  def throttled(:cast, {:request, _url}, %__MODULE__{} = _data) do
    raise "implement me"
  end

  # Late-arriving results from requests dispatched before we throttled.
  # We need to still forward these to the reply_to PID, but we cannot take
  # on any other request for now (as we're throttled!).
  def throttled(:info, {:fetch_result, _url, _result}, %__MODULE__{} = _data) do
    raise "implement me"
  end

  # Example: same idea as in `:active`, but we don't ratchet errors here.
  # We're already in a backoff, and a crashed task while throttled shouldn't
  # push us further into suspension.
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

    raise "implement me"
  end

  # Let's try to get active again!
  def suspended({:timeout, :probe}, :probe, _data) do
    raise "implement me"
  end

  # We got a request in the suspended state, so we can't do anything about it right now.
  # We need to queue it.
  def suspended(:cast, {:request, _url}, %__MODULE__{} = _data) do
    raise "implement me"
  end

  # Late-arriving results from requests dispatched before we throttled.
  # We need to still forward these to the reply_to PID, but we cannot take
  # on any other request for now (as we're throttled!).
  def suspended(:info, {:fetch_result, _url, _result}, %__MODULE__{} = _data) do
    raise "implement me"
  end

  # Example: same shape as `:throttled`.
  def suspended(:info, {:DOWN, ref, _, _, _}, %__MODULE__{} = data) do
    case pop_in(data.monitor_refs[ref]) do
      {nil, data} ->
        {:keep_state, data}

      {url, data} ->
        forward_result(data, url, {:error, %RuntimeError{message: "task exited"}})
        {:keep_state, update_in(data.inflight, &(&1 - 1))}
    end
  end

  ## Helpers

  defp forward_result(%__MODULE__{reply_to: pid, slug: slug}, url, result) do
    send(pid, {:crawl_result, slug, url, result})
    :ok
  end

  # When a `:fetch_result` comes in for a URL, find the monitor ref we set
  # up for its Task, drop the monitor, and remove it from `monitor_refs`.
  # Call this from your `:fetch_result` handlers so the `:DOWN` handlers
  # above only fire for tasks that genuinely crashed.
  defp demonitor_for_url(%__MODULE__{} = data, url) do
    case Enum.find(data.monitor_refs, &match?({_, ^url}, &1)) do
      {ref, _url} ->
        Process.demonitor(ref, [:flush])
        update_in(data.monitor_refs, &Map.delete(&1, ref))

      nil ->
        data
    end
  end

  # Error ratchet: each consecutive error bumps the counter; once we hit
  # `@suspend_threshold` we transition to `:suspended`.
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

  # Spawn the fetch task and monitor it so we get a `:DOWN` message if it
  # crashes. Returns the monitor ref so the caller can stash it in
  # `monitor_refs` alongside the URL.
  defp spawn_fetch(url) do
    parent = self()

    {:ok, pid} =
      Task.start(fn ->
        result =
          case HTTP.fetch(url) do
            {:ok, %{status: status, body: body}} when status in 200..299 -> {:ok, body}
            {:ok, %{status: status}} -> {:http_error, status}
            {:error, exception} -> {:error, exception}
          end

        send(parent, {:fetch_result, url, result})
      end)

    Process.monitor(pid)
  end
end
