require "test_helper"

module Aicoo
  class CtrSearchOpportunitiesTest < ActiveSupport::TestCase
    setup do
      @business = businesses(:suelog)
      @business.update!(gsc_site_url: "sc-domain:suelog.jp")
      @source = @business.data_sources.create!(source_type: "gsc", name: "GSC")
    end

    test "compares owned query and page results with other results in the same position band" do
      import_csv(<<~CSV)
        date,query,page,clicks,impressions,ctr,position
        2026-11-30,梅田 カフェ,https://suelog.jp/areas/cafe,1,100,0.01,8
        2026-12-01,梅田 カフェ,https://suelog.jp/areas/cafe,1,100,0.01,8
        2026-12-01,難波,https://suelog.jp/areas/namba,20,100,0.2,8
        2026-12-01,梅田,https://suelog.jp/areas/umeda,20,100,0.2,8
        2026-12-01,天満,https://suelog.jp/articles/tenma,20,100,0.2,8
        2026-12-01,外部,https://other.example/shops/1,0,500,0,8
        2026-12-01,値なし,https://suelog.jp/shops/2,,100,0,8
      CSV

      result = CtrSearchOpportunities.call(business: @business)
      item = result.opportunities.find { |entry| entry.query == "梅田 カフェ" }
      assert_equal "https://suelog.jp/areas/cafe", item.url
      assert_equal 200, item.impressions
      assert_equal 2, item.clicks
      assert_equal 0.01.to_d, item.ctr
      assert_equal 0.2.to_d, item.benchmark_ctr
      assert_equal 38.to_d, item.additional_clicks
      assert_equal Date.new(2026, 11, 30), result.start_date
      assert_equal Date.new(2026, 12, 1), result.end_date
      assert result.opportunities.none? { |entry| entry.query == "外部" }
      assert result.opportunities.none? { |entry| entry.query == "値なし" }
    end

    test "groups shops into one shared template and excludes shop report pages" do
      import_csv(<<~CSV)
        date,query,page,clicks,impressions,position
        2026-12-01,梅田 カフェ,https://suelog.jp/shops/1,2,100,8
        2026-12-01,喫煙 カフェ,https://suelog.jp/shops/1,1,50,9
        2026-12-01,難波 居酒屋,https://suelog.jp/shops/2,3,70,10
        2026-12-01,店舗 報告,https://suelog.jp/shops/2/shop_reports/new,0,1000,8
        2026-12-01,難波,https://suelog.jp/areas/namba,0,25,8
      CSV

      result = CtrSearchOpportunities.call(business: @business)
      template = result.opportunities.find { |item| item.kind == :shop_template }
      assert_equal 2, template.page_count
      assert_equal 220, template.impressions
      assert_equal 6, template.clicks
      assert_equal [ "梅田 カフェ", "難波 居酒屋", "喫煙 カフェ" ], template.example_queries
      assert_nil template.url
      assert_nil template.benchmark_ctr
      assert_nil template.additional_clicks
      assert_equal 1, result.opportunities.count { |item| item.kind == :shop_template }
      assert result.opportunities.none? { |item| item.url.to_s.include?("/shops/") }
      assert result.opportunities.any? { |item| item.url == "https://suelog.jp/areas/namba" }
    end

    test "shows low sample and missing peer data without inventing a benchmark" do
      import_csv(<<~CSV)
        date,query,page,clicks,impressions,ctr,position
        2026-12-01,難波 カフェ,https://suelog.jp/areas/namba,0,6,0,9.7
      CSV

      item = CtrSearchOpportunities.call(business: @business).opportunities.sole
      assert item.sample_warning
      assert_nil item.benchmark_ctr
      assert_nil item.additional_clicks
    end

    test "does not use a different business import and skips query-only imports" do
      other = businesses(:cards)
      other_source = other.data_sources.create!(source_type: "gsc", name: "Other")
      other_source.data_imports.create!(filename: "other.csv", imported_at: Time.current,
        processed_text: "date,query,page,clicks,impressions,position\n2026-12-01,other,https://suelog.jp/shops/1,0,100,8\n")
      import_csv("query,clicks,impressions,position\n梅田,1,100,8\n")

      assert_empty CtrSearchOpportunities.call(business: @business).opportunities
    end

    test "deduplicates repeated daily rows and ignores rows outside the latest 28 days" do
      import_csv(<<~CSV)
        date,query,page,clicks,impressions,position
        2026-10-01,梅田,https://suelog.jp/shops/1,0,1000,8
        2026-12-01,梅田,https://suelog.jp/shops/1,1,10,8
        2026-12-01,梅田,https://suelog.jp/shops/1,1,10,8
      CSV

      item = CtrSearchOpportunities.call(business: @business).opportunities.sole
      assert_equal 10, item.impressions
      assert_equal 1, item.clicks
    end

    private

    def import_csv(text)
      @source.data_imports.create!(filename: "gsc.csv", imported_at: Time.current, processed_text: text)
    end
  end
end
