defmodule Hexapedia.Graph do
  @moduledoc """
  Deterministic page-graph for Hexapedia. Owns three ETS tables:

    * `:hexapedia_categories` — `{slug, %{slug, name, articles, related}}`
    * `:hexapedia_articles`   — `{slug, %{slug, title, category, category_name, see_also}}`
    * `:hexapedia_counters`   — `{slug, integer}` request counter for error/delay logic

  The graph is generated once at `init/1` using the seed from `:persistent_term`.
  """

  use GenServer

  @categories [
    {"libraries", "Libraries"},
    {"otp-concepts", "OTP Concepts"},
    {"data-structures", "Data Structures"},
    {"deployment", "Deployment"},
    {"testing", "Testing"},
    {"metaprogramming", "Metaprogramming"},
    {"tooling", "Tooling"},
    {"ecosystem", "Ecosystem"},
    {"language-features", "Language Features"},
    {"performance", "Performance"}
  ]

  @articles_per_category 30
  @see_also_min 3
  @see_also_max 5
  @cross_category_prob 0.30

  # Per-category HTTP behavior profile. Categories not listed default to
  # `:normal` (200, no delay). "testing" is `:normal` at the HTTP level —
  # its "blocked" signal comes from robots.txt.
  @behaviors %{
    "otp-concepts" => :slow,
    "deployment" => :flaky,
    "libraries" => :throttled
  }

  @categories_table :hexapedia_categories
  @articles_table :hexapedia_articles
  @counters_table :hexapedia_counters

  def start_link(_arg \\ nil), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  def get_category(slug) do
    case :ets.lookup(@categories_table, slug) do
      [{^slug, data}] -> {:ok, data}
      [] -> :error
    end
  end

  def get_article(slug) do
    case :ets.lookup(@articles_table, slug) do
      [{^slug, data}] -> {:ok, data}
      [] -> :error
    end
  end

  def all_categories do
    @categories_table
    |> :ets.tab2list()
    |> Enum.map(fn {_slug, data} -> data end)
    |> Enum.sort_by(& &1.slug)
  end

  @doc """
  Atomically increments and returns the per-slug request counter.
  """
  def bump_counter(slug) do
    :ets.update_counter(@counters_table, slug, {2, 1}, {slug, 0})
  end

  @doc """
  Returns the behavior profile for a category — `:slow`, `:flaky`,
  `:throttled`, or `:normal` (default).
  """
  @spec category_behavior(String.t()) :: :slow | :flaky | :throttled | :normal
  def category_behavior(slug), do: Map.get(@behaviors, slug, :normal)

  @doc "Category slugs whose behavior is `:throttled`."
  @spec throttled_categories() :: [String.t()]
  def throttled_categories do
    for {slug, :throttled} <- @behaviors, do: slug
  end

  @doc "The full behavior map — used for rendering docs and startup logging."
  def behavior_map, do: @behaviors

  @impl true
  def init(:ok) do
    :ets.new(@categories_table, [:named_table, :public, :set, read_concurrency: true])
    :ets.new(@articles_table, [:named_table, :public, :set, read_concurrency: true])

    :ets.new(@counters_table, [
      :named_table,
      :public,
      :set,
      write_concurrency: true,
      read_concurrency: true
    ])

    seed = :persistent_term.get({Hexapedia, :seed})
    generate(seed)
    {:ok, %{}}
  end

  defp generate(seed) do
    :rand.seed(:exsss, {seed, seed + 1, seed + 2})

    articles_by_category =
      Map.new(@categories, fn {cat_slug, _name} ->
        {cat_slug, for(i <- 1..@articles_per_category, do: "#{cat_slug}-article-#{i}")}
      end)

    all_articles = articles_by_category |> Map.values() |> List.flatten()

    for {cat_slug, cat_name} <- @categories do
      cat_articles = Map.fetch!(articles_by_category, cat_slug)

      :ets.insert(
        @categories_table,
        {cat_slug,
         %{
           slug: cat_slug,
           name: cat_name,
           articles: cat_articles,
           related: pick_related_categories(cat_slug)
         }}
      )

      for slug <- cat_articles do
        :ets.insert(
          @articles_table,
          {slug,
           %{
             slug: slug,
             title: slug_to_title(slug),
             category: cat_slug,
             category_name: cat_name,
             see_also: pick_see_also(slug, cat_articles, all_articles)
           }}
        )
      end
    end

    :ok
  end

  defp pick_related_categories(this_slug) do
    others =
      @categories
      |> Enum.map(&elem(&1, 0))
      |> Enum.reject(&(&1 == this_slug))

    count = 2 + :rand.uniform(2)
    Enum.take_random(others, count)
  end

  defp pick_see_also(self_slug, cat_articles, all_articles) do
    count = @see_also_min + :rand.uniform(@see_also_max - @see_also_min + 1) - 1

    1..count
    |> Enum.map(fn _ ->
      if :rand.uniform() < @cross_category_prob do
        Enum.random(all_articles)
      else
        Enum.random(cat_articles)
      end
    end)
    |> Enum.uniq()
    |> Enum.reject(&(&1 == self_slug))
  end

  defp slug_to_title(slug) do
    slug
    |> String.split("-")
    |> Enum.map_join(" ", &String.capitalize/1)
  end
end
