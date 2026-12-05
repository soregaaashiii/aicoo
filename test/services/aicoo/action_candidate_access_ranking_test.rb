require "test_helper"
require "ostruct"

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
        expected_hourly_value_yen: 20_000,
        metadata: { "access_growth_score" => 30, "expected_access_gain" => 5 }
      )
      higher = candidate(
        title: "記事を追加する",
        action_type: "seo_article",
        final_score: 80,
        expected_hourly_value_yen: 10_000,
        metadata: { "access_growth_score" => 80, "expected_access_gain" => 20 }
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
        metadata: {
          "opportunity_type" => "search_intent_analysis",
          "access_growth_score" => 45,
          "expected_access_gain" => 10
        }
      )
      traffic_channel_candidate = candidate(
        title: "広告流入を見直す",
        action_type: "sales",
        generation_source: "traffic_channel",
        final_score: 40,
        metadata: { "access_growth_score" => 40, "expected_access_gain" => 8 }
      )

      result = ActionCandidateAccessRanking.call(candidates: [ search_candidate, traffic_channel_candidate ])

      assert_equal [ search_candidate.id, traffic_channel_candidate.id ], result.map(&:id)
      assert_equal [ 45.to_d, 40.to_d ], result.map(&:final_score)
    end

    test "does not rank an access candidate from profit or overall score alone" do
      ungrounded = candidate(
        title: "利益だけ高いSEO候補",
        action_type: "seo_improvement",
        final_score: 999,
        expected_hourly_value_yen: 999_999
      )
      ungrounded.update_columns(expected_profit_yen: 9_999_999)

      assert_empty ActionCandidateAccessRanking.call(candidates: [ ungrounded ])
    end

    test "ranks integrated opportunities by gsc and ga4 access growth instead of profit" do
      lower = integrated_candidate(
        title: "利益は高いがアクセス余地が小さい改善",
        snapshot_id: 901,
        expected_improvement_score: 80,
        impressions: 100,
        pageviews: 20,
        expected_click_gain: 1
      )
      higher = integrated_candidate(
        title: "アクセス余地が大きいtitle改善",
        snapshot_id: 902,
        expected_improvement_score: 10,
        impressions: 2_000,
        pageviews: 600,
        expected_click_gain: 24
      )
      lower.update_columns(expected_profit_yen: 9_999_999, expected_hourly_value_yen: 999_999)
      higher.update_columns(expected_profit_yen: -1_000, expected_hourly_value_yen: -1_000)

      ranking = ActionCandidateAccessRanking.new(candidates: [ lower, higher ], business: @business)
      result = ranking.call

      assert_equal [ higher.id, lower.id ], result.map(&:id)
      assert_operator ranking.metrics_for(higher).access_growth_score, :>, ranking.metrics_for(lower).access_growth_score
      assert_equal 24.to_d, ranking.metrics_for(higher).expected_access_gain
      assert_equal "gsc_ga4_access_growth", ranking.metrics_for(higher).ranking_source
    end

    test "keeps evidence backed new article candidates when integrated candidates exist" do
      integrated = integrated_candidate(title: "統合分析のtitle改善", snapshot_id: 903, expected_improvement_score: 25)
      new_article = candidate(
        title: "実データに基づく新規記事候補",
        action_type: "new_article_candidate",
        final_score: 99,
        generation_source: "business_analyzer",
        metadata: {
          "analyzer" => "Aicoo::BusinessAnalyzers::GenericOpportunityAnalyzer",
          "source_query" => "梅田 喫煙 カフェ",
          "article_candidate" => { "expected_pv" => 30 }
        }
      )

      ranking = ActionCandidateAccessRanking.new(candidates: [ new_article, integrated ], business: @business)
      result = ranking.call

      assert_equal [ new_article.id, integrated.id ], result.map(&:id)
      assert_equal 30.to_d, ranking.metrics_for(new_article).expected_access_gain
      assert_equal "PV", ranking.metrics_for(new_article).expected_access_gain_unit
    end

    test "does not restore an ungrounded old article candidate when integrated candidates exist" do
      integrated = integrated_candidate(title: "統合分析のtitle改善", snapshot_id: 903, expected_improvement_score: 25)
      ungrounded = candidate(
        title: "根拠指標のない旧記事候補",
        action_type: "new_article_candidate",
        final_score: 99,
        generation_source: "business_analyzer",
        metadata: { "source_query" => "梅田 喫煙" }
      )

      result = ActionCandidateAccessRanking.call(candidates: [ ungrounded, integrated ], business: @business)

      assert_equal [ integrated.id ], result.map(&:id)
    end

    test "uses only evidence backed integrated candidates when integrated analysis exists" do
      integrated = integrated_candidate(title: "GA4とGSCに基づく改善", snapshot_id: 904, expected_improvement_score: 25)
      unsupported = integrated_candidate(
        title: "実データのない改善",
        snapshot_id: 905,
        expected_improvement_score: 99,
        evidence_available: false
      )
      generic = candidate(
        title: "集計値から作られた供給不足候補",
        action_type: "data_preparation",
        final_score: 999,
        metadata: { "opportunity_type" => "supply_gap" }
      )

      result = ActionCandidateAccessRanking.call(candidates: [ generic, unsupported, integrated ], business: @business)

      assert_equal [ integrated.id ], result.map(&:id)
    end

    test "keeps the latest snapshot for the same article opportunity" do
      older = integrated_candidate(
        title: "同じ記事の古い改善",
        snapshot_id: 906,
        expected_improvement_score: 20,
        article_id: 77
      )
      latest = integrated_candidate(
        title: "同じ記事の最新改善",
        snapshot_id: 907,
        expected_improvement_score: 21,
        article_id: 77
      )

      result = ActionCandidateAccessRanking.call(candidates: [ older, latest ], business: @business)

      assert_equal [ latest.id ], result.map(&:id)
    end

    test "does not exclude access growth actions because expected profit is non positive" do
      candidate = integrated_candidate(
        title: "利益換算せず表示するアクセス改善",
        snapshot_id: 908,
        expected_improvement_score: 20,
        impressions: 1_500,
        expected_click_gain: 15
      )
      candidate.update_columns(expected_profit_yen: -1_000)

      result = ActionCandidateAccessRanking.call(candidates: [ candidate ], business: @business)

      assert_equal [ candidate.id ], result.map(&:id)
    end

    test "excludes integrated improvements that do not target access growth" do
      access = integrated_candidate(title: "順位改善", snapshot_id: 909, expected_improvement_score: 20)
      conversion = integrated_candidate(
        title: "CTA改善",
        snapshot_id: 910,
        expected_improvement_score: 99,
        opportunity_type: "cta_improvement"
      )

      result = ActionCandidateAccessRanking.call(candidates: [ conversion, access ], business: @business)

      assert_equal [ access.id ], result.map(&:id)
    end

    test "rejects a previously synthesized branded comparison article candidate" do
      stale = candidate(
        title: "「吸えログ 比較」向けの新規記事候補を作成する",
        action_type: "new_article_candidate",
        final_score: 100,
        generation_source: "business_analyzer",
        metadata: {
          "analyzer" => "Aicoo::BusinessAnalyzers::GenericOpportunityAnalyzer",
          "source_query" => "吸えログ 比較",
          "evidence" => { "query" => "吸えログ 比較" }
        }
      )

      assert_equal "synthetic_branded_comparison_query", Aicoo::ActionCandidateRankingGuard.rejection_reason(stale)
      assert_empty ActionCandidateAccessRanking.call(candidates: [ stale ])
    end

    test "rejects a saved branded comparison article without observed gsc demand" do
      stale = candidate(
        title: "「吸えログ 比較」向けの新規記事候補を作成する",
        action_type: "new_article_candidate",
        final_score: 100,
        generation_source: "business_analyzer",
        metadata: {
          "suelog_site_insights" => true,
          "article_candidate" => { "search_query" => "吸えログ 比較", "expected_pv" => 345 },
          "impressions" => 4_308,
          "expected_pv" => 345,
          "work_type" => "new_article"
        }
      )

      assert_equal "synthetic_branded_comparison_query", Aicoo::ActionCandidateRankingGuard.rejection_reason(stale)
      assert_empty ActionCandidateAccessRanking.call(candidates: [ stale ], business: @business)
    end

    test "keeps a branded comparison article when gsc demand is observed" do
      observed = candidate(
        title: "「吸えログ 比較」向けの新規記事候補を作成する",
        action_type: "new_article_candidate",
        final_score: 100,
        generation_source: "business_analyzer",
        metadata: {
          "suelog_site_insights" => true,
          "query" => "吸えログ 比較",
          "expected_pv" => 20,
          "work_type" => "new_article"
        }
      )
      observed.update_columns(
        metadata: observed.metadata.to_h.merge(
          "evidence" => observed.metadata.to_h.fetch("evidence", {}).merge(
            "items" => [ { "source" => "gsc", "keyword" => "吸えログ 比較", "current_value" => 25 } ]
          )
        )
      )
      observed.reload

      assert_nil Aicoo::ActionCandidateRankingGuard.rejection_reason(observed)
      assert_equal [ observed.id ], ActionCandidateAccessRanking.call(candidates: [ observed ], business: @business).map(&:id)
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

    def integrated_candidate(title:, snapshot_id:, expected_improvement_score:, article_id: snapshot_id,
                             evidence_available: true, opportunity_type: "ctr_improvement", impressions: 1_000,
                             ctr: 0.01, position: 12, query_count: 5, pageviews: 300,
                             active_users: 150, expected_click_gain: 10)
      candidate(
        title:,
        action_type: "article_update",
        final_score: 0,
        generation_source: "business_analyzer",
        metadata: {
          "value_model_name" => Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME,
          "analysis_source" => "article_analytics_snapshot",
          "snapshot_id" => snapshot_id,
          "article_id" => article_id,
          "article_path" => "/articles/#{article_id}",
          "opportunity_type" => opportunity_type,
          "expected_improvement_score" => expected_improvement_score,
          "estimated_work_hours" => 0.5,
          "execution_brief" => {
            "evidence" => {
              "gsc" => {
                "available" => evidence_available,
                "impressions" => impressions,
                "ctr" => ctr,
                "average_position" => position,
                "query_count" => query_count
              },
              "ga4" => {
                "available" => evidence_available,
                "pageviews" => pageviews,
                "active_users" => active_users
              },
              "shop_click" => { "available" => evidence_available }
            },
            "expected_result" => { "expected_click_gain" => expected_click_gain }
          }
        }
      )
    end
  end
end
