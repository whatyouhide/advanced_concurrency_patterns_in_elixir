defmodule Crawler.ParserTest do
  use ExUnit.Case, async: true

  alias Crawler.Parser

  @base "http://localhost:4000/"

  test "extracts same-host absolute links" do
    html = """
    <html><body>
      <a href="http://localhost:4000/articles/a-article-1">art</a>
      <a href="http://localhost:4000/category/libraries">cat</a>
    </body></html>
    """

    assert Parser.extract_links(html, @base) == [
             "http://localhost:4000/articles/a-article-1",
             "http://localhost:4000/category/libraries"
           ]
  end

  test "strips fragments from same-host links" do
    html = ~s(<a href="http://localhost:4000/x#section">frag</a>)

    assert Parser.extract_links(html, @base) == ["http://localhost:4000/x"]
  end

  test "filters off-host, mailto, javascript, relative, and anchor-only links" do
    html = """
    <a href="http://other.example/x">off</a>
    <a href="mailto:a@b.c">mail</a>
    <a href="javascript:void(0)">js</a>
    <a href="#section">frag</a>
    <a href="/relative">rel</a>
    """

    assert Parser.extract_links(html, @base) == [
             "http://localhost:4000/",
             "http://localhost:4000/relative"
           ]
  end

  test "deduplicates repeated links" do
    html = ~s(<a href="http://localhost:4000/x">1</a><a href="http://localhost:4000/x">2</a>)

    assert Parser.extract_links(html, @base) == ["http://localhost:4000/x"]
  end

  test "returns [] for unparseable input" do
    assert Parser.extract_links("", @base) == []
  end
end
