require "test_helper"

module Aicoo
  class ActionCandidateCtrRankingTest < ActiveSupport::TestCase
    setup do
      @business = businesses(:suelog)
    end

    test "ranks ctr improvements by additional clicks without using profit" do
      higher = integrated_candidate(
        title: "表示回数の多いページのCTRを改善する",
        snapshot_id: 1_001,
        article_id: 101,
        impressions: 2_000,
        ctr: 0.01,
        position: 8
      )
      lower = integrated_candidate(
        title: "表示回数の少ないページのCTRを改善する",
        snapshot_id: 1_002,
        article_id: 102,
        impressions: 500,
        ctr: 0.01,
        position: 8
      )
      higher.update_columns(expected_profit_yen: -1_000, expected_hourly_value_yen: -1_000)
      lower.update_columns(expected_profit_yen: 9_999_999, expected_hourly_value_yen: 999_999)

      ranking = ActionCandidateCtrRanking.new(candidates: [ lower, higher ], business: @business)
      result = ranking.call

      assert_equal [ higher.id, lower.id ], result.map(&:id)
      assert_equal 0.01.to_d, ranking.metrics_for(higher).current_ctr
      assert_equal 0.03.to_d, ranking.metrics_for(higher).target_ctr
      assert_equal 40.to_d, ranking.metrics_for(higher).expected_click_gain
      assert_equal "gsc_ctr_improvement", ranking.metrics_for(higher).ranking_source
    end

    test "excludes non ctr opportunities and pages already meeting the target ctr" do
      eligible = integrated_candidate(title: "CTR改善", snapshot_id: 1_003, article_id: 103)
      rank_improvement = integrated_candidate(
        title: "順位改善",
        snapshot_id: 1_004,
        article_id: 104,
        opportunity_type: "rank_improvement"
      )
      target_met = integrated_candidate(
        title: "目標CTR達成済み",
        snapshot_id: 1_005,
        article_id: 105,
        ctr: 0.04,
        position: 8
      )
      no_gsc = integrated_candidate(
        title: "GSC未接続",
        snapshot_id: 1_006,
        article_id: 106,
        gsc_available: false
      )

      result = ActionCandidateCtrRanking.call(
        candidates: [ rank_improvement, target_met, no_gsc, eligible ],
        business: @business
      )

      assert_equal [ eligible.id ], result.map(&:id)
    end

    test "keeps only the latest snapshot for the same article" do
      older = integrated_candidate(title: "古いCTR改善", snapshot_id: 1_007, article_id: 107)
      latest = integrated_candidate(title: "最新のCTR改善", snapshot_id: 1_008, article_id: 107)

      result = ActionCandidateCtrRanking.call(candidates: [ older, latest ], business: @business)

      assert_equal [ latest.id ], result.map(&:id)
    end

    test "normalizes a percentage ctr before calculating the gap" do
      candidate = integrated_candidate(
        title: "百分率保存のCTR改善",
        snapshot_id: 1_009,
        article_id: 109,
        impressions: 1_000,
        ctr: 1.5,
        position: 12
      )

      ranking = ActionCandidateCtrRanking.new(candidates: [ candidate ], business: @business)

      assert_equal [ candidate.id ], ranking.call.map(&:id)
      assert_equal 0.015.to_d, ranking.metrics_for(candidate).current_ctr
      assert_equal 0.02.to_d, ranking.metrics_for(candidate).target_ctr
      assert_equal 5.to_d, ranking.metrics_for(candidate).expected_click_gain
    end

    private

    def integrated_candidate(title:, snapshot_id:, article_id:, opportunity_type: "ctr_improvement",
                             impressions: 1_000, ctr: 0.01, position: 12, gsc_available: true)
      record = @business.action_candidates.create!(
        title:,
        action_type: "article_update",
        status: "proposal",
        generation_source: "business_analyzer",
        metadata: {
          "value_model_name" => Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME,
          "analysis_source" => "article_analytics_snapshot",
          "snapshot_id" => snapshot_id,
          "article_id" => article_id,
          "article_path" => "/articles/#{article_id}",
          "opportunity_type" => opportunity_type,
          "expected_improvement_score" => 50,
          "execution_brief" => {
            "target" => {
              "article_title" => title,
              "article_path" => "/articles/#{article_id}"
            },
            "evidence" => {
              "gsc" => {
                "available" => gsc_available,
                "impressions" => impressions,
                "ctr" => ctr,
                "average_position" => position
              }
            },
            "recommended_changes" => [
              { "instruction" => "検索意図に合わせてtitleとmeta descriptionを改善する。" }
            ]
          }
        }
      )
      record.reload
    end
  end
end
