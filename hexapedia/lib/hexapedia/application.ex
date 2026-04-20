defmodule Hexapedia.Application do
  @moduledoc false

  use Application

  require Logger

  @impl true
  def start(_type, _args) do
    config = load_config()
    store_config(config)

    children = [
      Hexapedia.Graph,
      Hexapedia.RateLimiter,
      {Bandit, plug: Hexapedia.Router, port: config.port}
    ]

    Logger.info(
      "Hexapedia listening on http://localhost:#{config.port} " <>
        "(seed=#{config.seed}, global=#{config.global_rate_limit}/s, " <>
        "per-cat=#{config.category_rate_limit}/#{config.category_rate_window_s}s)"
    )

    opts = [strategy: :one_for_one, name: Hexapedia.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp load_config do
    %{
      port: env_int("HEXAPEDIA_PORT", 4000),
      seed: env_int("HEXAPEDIA_SEED", 42),
      global_rate_limit: env_int("HEXAPEDIA_GLOBAL_RATE_LIMIT", 100),
      category_rate_limit: env_int("HEXAPEDIA_CATEGORY_RATE_LIMIT", 5),
      category_rate_window_s: env_int("HEXAPEDIA_CATEGORY_RATE_WINDOW_S", 10),
      slow_min_ms: env_int("HEXAPEDIA_SLOW_MIN_MS", 1000),
      slow_max_ms: env_int("HEXAPEDIA_SLOW_MAX_MS", 3000),
      error_rate: env_float("HEXAPEDIA_ERROR_RATE", 0.3)
    }
  end

  defp store_config(config) do
    Enum.each(config, fn {k, v} ->
      :persistent_term.put({Hexapedia, k}, v)
    end)
  end

  defp env_int(key, default) do
    case System.get_env(key) do
      nil -> default
      val -> String.to_integer(val)
    end
  end

  defp env_float(key, default) do
    case System.get_env(key) do
      nil ->
        default

      val ->
        case Float.parse(val) do
          {f, _} -> f
          :error -> default
        end
    end
  end
end
