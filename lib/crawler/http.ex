defmodule Crawler.HTTP do
  @moduledoc """
  Thin HTTP-fetch wrapper over `Req`.

  Normalizes the result into the shape the rest of the crawler expects.

  `Req` uses `Finch` under the hood, which in turn uses `NimblePool` for
  HTTP connection pooling. We don't have to configure any of that,
  which is the point of block 1's pooling discussion: Req/Finch gives
  us a tuned HTTP pool for free.
  """

  require Logger

  @type response :: %{
          status: 100..599,
          headers: %{optional(String.t()) => [String.t()]},
          body: binary()
        }

  @doc """
  Fetches a URL and returns `{:ok, response}` for any response the server
  produced.

  Actual transport failures (connection refused, timeouts, DNS) come
  back as `{:error, %{reason: ...}}`.
  """
  @spec fetch(String.t()) :: {:ok, response()} | {:error, Exception.t()}
  def fetch(url) when is_binary(url) do
    req_opts = [
      url: url,
      receive_timeout: to_timeout(second: 10),
      headers: [{"user-agent", "acpe-crawler/0.1 (+training)"}],
      retry: false,
      decode_body: false
    ]

    case Req.request(req_opts) do
      {:ok, %Req.Response{status: status, headers: headers, body: body}} ->
        {:ok, %{status: status, headers: headers, body: body || ""}}

      {:error, exception} ->
        Logger.debug("Request failed to #{url}: #{Exception.message(exception)}")
        {:error, exception}
    end
  end
end
