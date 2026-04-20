defmodule Crawler.Formatter do
  @moduledoc """
  Utility functions for formatting things when outputting.
  """

  @doc """
  Formats into a readable size.

  ## Examples

      iex> to_string(format_readable_size(19))
      "19.0"

      iex> to_string(format_readable_size(8499))
      "8499"

      iex> to_string(format_readable_size(123421))
      "123.4k"

      iex> to_string(format_readable_size(874939373))
      "874.9M"

  """
  @spec format_readable_size(number()) :: String.Chars.t()
  def format_readable_size(n) when n < 10, do: Float.round(n * 1.0, 2)
  def format_readable_size(n) when n < 1000, do: Float.round(n * 1.0, 1)
  def format_readable_size(n) when n < 10_000, do: round(n)
  def format_readable_size(n) when n < 100_000, do: "#{Float.round(n / 1_000, 1)}k"
  def format_readable_size(n) when n < 1_000_000, do: "#{Float.round(n / 1_000, 1)}k"
  def format_readable_size(n) when n < 1_000_000_000, do: "#{Float.round(n / 1_000_000, 1)}M"

  @doc """
  Formats a byte count as a human-readable size with SI units.

  ## Examples

      iex> format_readable_bytes(0)
      "0 B"

      iex> format_readable_bytes(512)
      "512 B"

      iex> format_readable_bytes(15_360)
      "15.4 kB"

      iex> format_readable_bytes(2_500_000)
      "2.5 MB"

      iex> format_readable_bytes(4_500_000_000)
      "4.5 GB"

  """
  @spec format_readable_bytes(non_neg_integer()) :: String.t()
  def format_readable_bytes(n) when n < 1_000, do: "#{n} B"
  def format_readable_bytes(n) when n < 1_000_000, do: "#{Float.round(n / 1_000, 1)} kB"
  def format_readable_bytes(n) when n < 1_000_000_000, do: "#{Float.round(n / 1_000_000, 1)} MB"
  def format_readable_bytes(n), do: "#{Float.round(n / 1_000_000_000, 1)} GB"

  @doc """
  """
  @spec format_readable_size(non_neg_integer()) :: String.Chars.t()
  def format_elapsed_us(n) when n < 1000, do: "#{n} µs"
  def format_elapsed_us(n) when n < 100_000, do: "#{Float.round(n / 1000, 1)} ms"
  def format_elapsed_us(n) when n < 1_000_000, do: "#{round(n / 1000)} ms"
  def format_elapsed_us(n), do: "#{Float.round(n / 1_000_000, 1)} s"
end
