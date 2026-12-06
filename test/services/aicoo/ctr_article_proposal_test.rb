require "test_helper"

module Aicoo
  class CtrArticleProposalTest < ActiveSupport::TestCase
    Fetcher = Struct.new(:response, :calls) do
      def get(url, redirects_remaining:)
        calls << [url, redirects_remaining]
        response
      end
    end
    Client = Struct.new(:result, :prompts) do
      def create_json(prompt:, schema_name:, schema:)
        prompts << prompt
        { parsed: result }
      end
    end

    setup do
      @business = businesses(:cards)
      @business.gsc_site_url = "sc-domain:suelog.jp"
      @opportunity = CtrSearchOpportunities::Opportunity.new(
        "https://suelog.jp/articles/umeda-shisha-bar-matome", "aqua シーシャバー 大阪梅田店",
        1.to_d, 0.to_d, 0.to_d, 8.to_d, nil, nil, true, :page, nil, []
      )
      html = <<~HTML
        <html><head><title>梅田のシーシャバーまとめ</title><meta name="description" content="梅田でシーシャを楽しめるお店を紹介します。"></head>
        <body><article><h1>梅田のシーシャバーまとめ</h1><p>梅田でシーシャを楽しめるお店を紹介します。お店ごとの雰囲気や利用シーンを比較できるガイドです。初めて訪れる方も参考にできます。</p></article></body></html>
      HTML
      @fetcher = Fetcher.new(PublicHttpFetcher::Response.new(html, "text/html; charset=utf-8", 200, @opportunity.url), [])
      @client = Client.new({ "title" => "梅田のシーシャバーまとめ｜雰囲気で選ぶ", "description" => "梅田でシーシャを楽しめるお店の雰囲気や利用シーンを紹介します。", "evidence" => "お店ごとの雰囲気や利用シーンを比較できるガイド", "query_relevance" => "different" }, [])
    end

    test "generates from article content without treating a shop query as the article title" do
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call
      assert_equal "梅田のシーシャバーまとめ", result[:article_title]
      assert_equal "梅田のシーシャバーまとめ", result[:current_seo_title]
      assert_equal "梅田でシーシャを楽しめるお店を紹介します。", result[:current_meta_description]
      assert_equal "梅田のシーシャバーまとめ｜雰囲気で選ぶ", result[:title]
      assert_equal "different", result[:query_relevance]
      assert_includes @client.prompts.first, "検索語は記事名ではなく"
      assert_includes @client.prompts.first, "SEOタイトルとメタディスクリプション"
      assert_includes @client.prompts.first, "お店ごとの雰囲気"
      assert_equal [[@opportunity.url, 0]], @fetcher.calls
    end

    test "decodes a binary HTTP response before comparing Japanese evidence" do
      @fetcher.response = @fetcher.response.with(body: @fetcher.response.body.b)
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call

      assert_equal "梅田のシーシャバーまとめ", result[:current_seo_title]
      assert_equal "お店ごとの雰囲気や利用シーンを比較できるガイド", result[:evidence]
    end

    test "rejects unsupported evidence rather than displaying a fabricated proposal" do
      @client.result["evidence"] = "本文にない根拠です"
      assert_raises(CtrArticleProposal::Error) { CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call }
    end

    test "does not call the model if the article is missing" do
      @fetcher.response = PublicHttpFetcher::Response.new("<html><h1>not found</h1></html>", "text/html", 200, @opportunity.url)
      assert_raises(CtrArticleProposal::Error) { CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call }
      assert_empty @client.prompts
    end

    test "does not use surrounding navigation or footer as article evidence" do
      html = <<~HTML
        <html><head><title>記事</title></head><body><article><h1>記事の見出し</h1>
        <div class="article-body" data-article-body="true">この記事の本文では梅田のお店について説明しています。内容を確認するために十分な長さの本文を掲載しています。</div>
        <div>記事ではない周辺情報です。</div></article></body></html>
      HTML
      @fetcher.response = PublicHttpFetcher::Response.new(html.b, "text/html; charset=utf-8", 200, @opportunity.url)
      @client.result["evidence"] = "記事ではない周辺情報です。"

      assert_raises(CtrArticleProposal::Error) { CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call }
    end

    test "refuses off-domain targets before making a request" do
      @opportunity = @opportunity.with(url: "https://other.example/articles/test")
      assert_raises(CtrArticleProposal::Error) { CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call }
      assert_empty @fetcher.calls
    end

    test "distinguishes fetch timeouts and missing articles" do
      [
        [ "fetch failed: Net::ReadTimeout", "タイムアウト" ],
        [ "HTTP 404", "HTTP 404" ]
      ].each do |reason, expected|
        failing_fetcher = Object.new
        failing_fetcher.define_singleton_method(:get) { |*, **| raise PublicHttpFetcher::Error, reason }
        error = assert_raises(CtrArticleProposal::Error) do
          CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: failing_fetcher, client: @client).call
        end
        assert_includes error.message, expected
      end
      assert_empty @client.prompts
    end
  end
end
