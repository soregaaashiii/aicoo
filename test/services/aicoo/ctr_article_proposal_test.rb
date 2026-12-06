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
      @client = Client.new({ "title" => "梅田のシーシャバーまとめ｜雰囲気で選ぶ", "description" => "梅田でシーシャを楽しめるお店の雰囲気や利用シーンを紹介します。", "evidence" => "お店ごとの雰囲気や利用シーンを比較できるガイド", "description_evidence" => "初めて訪れる方も参考にできます", "title_reason" => "記事の比較内容を伝えます。", "description_reason" => "利用シーンを説明します。", "query_relevance" => "different" }, [])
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
      assert_includes @client.prompts.first, '"impressions":1'
      assert_includes @client.prompts.first, '"low_sample":true'
      assert_equal "記事の比較内容を伝えます。", result[:title_reason]
      assert_equal "利用シーンを説明します。", result[:description_reason]
      assert_equal [[@opportunity.url, 0]], @fetcher.calls
    end

    test "decodes a binary HTTP response before comparing Japanese evidence" do
      @fetcher.response = @fetcher.response.with(body: @fetcher.response.body.b)
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call

      assert_equal "梅田のシーシャバーまとめ", result[:current_seo_title]
      assert_equal "お店ごとの雰囲気や利用シーンを比較できるガイド", result[:evidence]
    end

    test "uses a clearly identified article fallback when AI evidence is unsupported" do
      @client.result["evidence"] = "本文にない根拠です"
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call
      assert_equal :article, result[:draft_source]
      assert_includes result[:warning], "根拠を満たさなかった"
      assert_not_includes result[:evidence], "本文にない根拠です"
      assert result[:description_unchanged]
    end

    test "rejects an unsupported description citation or missing reason" do
      @client.result["description_evidence"] = "記事には存在しない説明文です"
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call
      assert_equal :article, result[:draft_source]
      @client.result["description_evidence"] = "初めて訪れる方も参考にできます"
      @client.result["title_reason"] = ""
      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call
      assert_equal :article, result[:draft_source]
    end

    test "uses the configured global OpenAI key instead of only the environment" do
      profile = DataSourceCostProfile.find_or_initialize_by(source_key: "openai")
      profile.update!(name: "OpenAI", api_key: "configured-test-key")
      original = OpenaiResponsesClient.method(:new)
      received_key = nil
      client = @client
      OpenaiResponsesClient.define_singleton_method(:new) do |api_key:|
        received_key = api_key
        client
      end

      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher).call
      assert_equal "configured-test-key", received_key
      assert_equal :ai, result[:draft_source]
    ensure
      OpenaiResponsesClient.define_singleton_method(:new, original) if original
    end

    test "falls back to environment key when no global key is stored" do
      previous = ENV["OPENAI_API_KEY"]
      ENV["OPENAI_API_KEY"] = "environment-test-key"
      DataSourceCostProfile.where(source_key: "openai").update_all(api_key: nil)
      original = OpenaiResponsesClient.method(:new)
      received_key = nil
      client = @client
      OpenaiResponsesClient.define_singleton_method(:new) do |api_key:|
        received_key = api_key
        client
      end

      CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher).call
      assert_equal "environment-test-key", received_key
    ensure
      previous.nil? ? ENV.delete("OPENAI_API_KEY") : ENV["OPENAI_API_KEY"] = previous
      OpenaiResponsesClient.define_singleton_method(:new, original) if original
    end

    test "includes the saved GSC date range and metrics in the generation input" do
      opportunity = @opportunity.with(impressions: 100.to_d, clicks: 4.to_d, ctr: 0.04.to_d, benchmark_ctr: 0.06.to_d, sample_warning: false)
      CtrArticleProposal.new(business: @business, opportunity: opportunity, fetcher: @fetcher, client: @client,
                             start_date: Date.new(2026, 11, 1), end_date: Date.new(2026, 11, 28)).call
      prompt = @client.prompts.first
      assert_includes prompt, '"start_date":"2026-11-01"'
      assert_includes prompt, '"end_date":"2026-11-28"'
      assert_includes prompt, '"impressions":100'
      assert_includes prompt, '"clicks":4'
      assert_includes prompt, '"benchmark_ctr":0.06'
    end

    test "does not call the model if the article is missing" do
      @fetcher.response = PublicHttpFetcher::Response.new("<html><h1>not found</h1></html>", "text/html", 200, @opportunity.url)
      assert_raises(CtrArticleProposal::Error) { CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call }
      assert_empty @client.prompts
    end

    test "does not use surrounding navigation or footer as article evidence" do
      html = <<~HTML
        <html><head><title>記事</title></head><body><article><h1>記事の見出し</h1>
        <div class="article-body" data-article-body="true">この記事の本文では梅田のお店について説明しています。内容を確認するために十分な長さの本文を掲載しています。お店を探す方に役立つ情報を紹介します。</div>
        <div>記事ではない周辺情報です。</div></article></body></html>
      HTML
      @fetcher.response = PublicHttpFetcher::Response.new(html.b, "text/html; charset=utf-8", 200, @opportunity.url)
      @client.result["evidence"] = "記事ではない周辺情報です。"

      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: @client).call
      assert_equal :article, result[:draft_source]
      assert_not_includes result[:evidence], "記事ではない周辺情報です。"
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

    test "AI timeout returns a draft based on the article summary, not a guessed claim" do
      html = <<~HTML
        <html><head><title>現在のSEOタイトル</title><meta name="description" content="現在の説明文です。"></head>
        <body><article><header><h1>梅田の完全個室居酒屋10選</h1><p>梅田の完全個室で喫煙できる居酒屋を紹介します。接待やデートの店選びに役立つ情報をまとめました。</p></header>
        <div data-article-body="true">梅田の居酒屋を紹介する記事です。掲載店の情報を確認してから利用するようにしてください。検索する方の参考となる情報をまとめています。</div></article></body></html>
      HTML
      @fetcher.response = PublicHttpFetcher::Response.new(html.b, "text/html; charset=utf-8", 200, @opportunity.url)
      failing_client = Object.new
      failing_client.define_singleton_method(:create_json) { |**| raise Timeout::Error }

      result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: failing_client).call
      assert_equal :article, result[:draft_source]
      assert_equal "梅田の完全個室居酒屋10選", result[:title]
      assert_equal "梅田の完全個室で喫煙できる居酒屋を紹介します。接待やデートの店選びに役立つ情報をまとめました。", result[:description]
      assert_includes result[:warning], "時間内に完了しなかった"
      assert_not result[:description_unchanged]
    end

    test "distinguishes AI authorization and rate limits without exposing API response bodies" do
      [ [ "401", "認証または権限" ], [ "429", "利用制限または利用枠" ] ].each do |status, expected|
        failing_client = Object.new
        failing_client.define_singleton_method(:create_json) { |**| raise OpenaiResponsesClient::Error, "OpenAI API error: #{status} secret-response" }
        result = CtrArticleProposal.new(business: @business, opportunity: @opportunity, fetcher: @fetcher, client: failing_client).call
        assert_includes result[:warning], expected
        assert_not_includes result[:warning], "secret-response"
        assert_equal :article, result[:draft_source]
      end
    end
  end
end
