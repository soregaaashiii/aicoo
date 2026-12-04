require "test_helper"

module Aicoo
  module UniversalAnalysisEngine
    class OpportunityPatternDetectorTest < ActiveSupport::TestCase
      test "verification gap explains the work without leaking internal asset keys" do
        business = businesses(:suelog)
        signal = Signal.new(
          business: business,
          query: "梅田 喫煙 居酒屋",
          page_path: nil,
          asset_label: "店舗",
          target_label: "梅田 喫煙 居酒屋",
          target_type: "query",
          source: "gsc",
          impressions: 0,
          clicks: 0,
          ctr: 0,
          position: 0,
          sessions: 0,
          pageviews: 0,
          conversions: 0,
          conversion_events: 0,
          activity_count: 0,
          demand_score: 10,
          supply_score: 1,
          conversion_intent_score: 2,
          asset_match_score: 1,
          ga4_engagement_score: 50,
          work_cost: 0.5,
          roi_score: 1,
          expected_value_yen: 8_000,
          metadata: {}
        )

        issue = OpportunityPatternDetector.call(business: business, signals: [ signal ])
          .find { |row| row.key == "verification_gap" }

        assert issue
        assert_equal 15, issue.quantity
        assert_equal "件", issue.unit
        assert_includes issue.why, "最新コンテンツ"
        assert_equal "確認済みデータ +15件、比較検討時の情報信頼性向上", issue.expected_effect
        assert_not_includes issue.why, "verified_listings"
        assert_not_includes issue.why, "fresh_content"
        assert_not_includes issue.why, "measured_conversion_events"
      end

      test "ambiguous branded comparison becomes one intent validation issue" do
        business = businesses(:suelog)
        signal = Signal.new(
          business: business,
          query: "吸えログ 比較",
          page_path: nil,
          asset_label: "吸えログ 比較",
          target_label: "吸えログ 比較",
          target_type: "comparison_query",
          source: "query",
          impressions: 1_000,
          clicks: 5,
          ctr: 0.005,
          position: 8,
          sessions: 0,
          pageviews: 0,
          conversions: 0,
          conversion_events: 0,
          activity_count: 0,
          demand_score: 1_025,
          supply_score: 1,
          conversion_intent_score: 1.45,
          asset_match_score: 0.2,
          ga4_engagement_score: 0,
          work_cost: 0.5,
          roi_score: 1,
          expected_value_yen: 100_000,
          metadata: {}
        )

        issues = OpportunityPatternDetector.call(business: business, signals: [ signal ])

        assert_equal 1, issues.size
        assert_equal "search_intent_analysis", issues.first.key
        assert_equal "opportunity_validation", issues.first.action_type
        assert_equal "search_intent_analysis", issues.first.metadata.fetch("work_type")
        assert_includes issues.first.why, "比較対象"
      end
    end
  end
end
