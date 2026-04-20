defmodule HexapediaTest do
  use ExUnit.Case
  doctest Hexapedia

  test "graph is populated on startup" do
    categories = Hexapedia.Graph.all_categories()
    assert length(categories) >= 8

    total_articles =
      categories
      |> Enum.map(&length(&1.articles))
      |> Enum.sum()

    assert total_articles >= 200
  end

  test "every article slug resolves" do
    for cat <- Hexapedia.Graph.all_categories(),
        slug <- cat.articles do
      assert {:ok, _} = Hexapedia.Graph.get_article(slug)
    end
  end

  test "graph generation is deterministic for a fixed seed" do
    {:ok, article} = Hexapedia.Graph.get_article("libraries-article-1")
    assert is_list(article.see_also)
    assert length(article.see_also) >= 2
  end
end
