require "test_helper"

module Aicoo
  class ActionCandidateAccessRankingTest < ActiveSupport::TestCase
    setup do
      @business = businesses(:suelog)
    end

    test "returns active access growth candidates in recommendation order" do
      lower = candidate(
        title: "検索順位を改善する",
        action_type: "seo_improvement",
        final_score: 30,
        expected_hourly_value_yen: 20_000
      )
      higher = candidate(
        title: "記事を追加する",
        action_type: "seo_article",
        final_score: 80,
        expected_hourly_value_yen: 10_000
      )
      conversion = candidate(
        title: "CV導線を改善する",
        action_type: "ui_improvement",
        final_score: 100,
        metadata: { "opportunity_type" => "high_traffic_low_conversion" }
      )
      completed = candidate(
        title: "完了したSEO改善",
        action_type: "seo_improvement",
        status: "done",
        final_score: 120
      )

      result = ActionCandidateAccessRanking.call(candidates: [ higher, lower, conversion, completed ])

      assert_equal [ higher.id, lower.id ], result.map(&:id)
    end

    test "uses saved opportunity and traffic channel classification without inventing a new score" do
      search_candidate = candidate(
        title: "検索意図を確認する",
        action_type: "opportunity_validation",
        final_score: 45,
        metadata: { "opportunity_type" => "search_intent_analysis" }
      )
      traffic_channel_candidate = candidate(
        title: "広告流入を見直す",
        action_type: "sales",
        generation_source: "traffic_channel",
        final_score: 40
      )

      result = ActionCandidateAccessRanking.call(candidates: [ search_candidate, traffic_channel_candidate ])

      assert_equal [ search_candidate.id, traffic_channel_candidate.id ], result.map(&:id)
      assert_equal [ 45.to_d, 40.to_d ], result.map(&:final_score)
    end

    private

    def candidate(title:, action_type:, final_score:, status: "proposal", expected_hourly_value_yen: 0,
                  generation_source: "manual", metadata: {})
      record = @business.action_candidates.create!(
        title:,
        action_type:,
        status:,
        generation_source:,
        final_score:,
        expected_hourly_value_yen:,
        metadata:
      )
      record.update_columns(
        final_score:,
        expected_hourly_value_yen:,
        status:
      )
      record.reload
    end
  end
end
