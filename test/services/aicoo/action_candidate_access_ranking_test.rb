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

    test "ranks integrated gsc and ga4 opportunities by grounded expected profit" do
      lower = integrated_candidate(title: "低効果のCTA改善", snapshot_id: 901, expected_improvement_score: 12)
      higher = integrated_candidate(title: "高効果のtitle改善", snapshot_id: 902, expected_improvement_score: 30)
      profits = { lower.id => 20_000, higher.id => 80_000 }

      with_singleton_stub(Aicoo::ArticleOpportunityExpectedProfit, :call, lambda { |record, context:|
        assert_instance_of Aicoo::ArticleOpportunityExpectedProfit::Context, context
        OpenStruct.new(expected_profit_yen: profits.fetch(record.id))
      }) do
        ranking = ActionCandidateAccessRanking.new(candidates: [ lower, higher ], business: @business)
        result = ranking.call

        assert_equal [ higher.id, lower.id ], result.map(&:id)
        assert_equal 80_000.to_d, ranking.metrics_for(higher).expected_profit_yen
        assert_equal Aicoo::ArticleOpportunityExpectedProfit::MODEL_NAME, ranking.metrics_for(higher).ranking_source
      end
    end

    test "does not mix legacy article candidates when integrated candidates exist" do
      integrated = integrated_candidate(title: "統合分析のtitle改善", snapshot_id: 903, expected_improvement_score: 25)
      legacy = candidate(
        title: "旧分析の記事候補",
        action_type: "new_article_candidate",
        final_score: 99,
        generation_source: "business_analyzer",
        metadata: { "analyzer" => "Aicoo::BusinessAnalyzers::GenericOpportunityAnalyzer", "source_query" => "梅田 喫煙" }
      )

      with_singleton_stub(Aicoo::ArticleOpportunityExpectedProfit, :call, ->(*) { OpenStruct.new(expected_profit_yen: 50_000) }) do
        result = ActionCandidateAccessRanking.call(candidates: [ legacy, integrated ], business: @business)

        assert_equal [ integrated.id ], result.map(&:id)
      end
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

      with_singleton_stub(Aicoo::ArticleOpportunityExpectedProfit, :call, ->(*) { OpenStruct.new(expected_profit_yen: 50_000) }) do
        result = ActionCandidateAccessRanking.call(candidates: [ generic, unsupported, integrated ], business: @business)

        assert_equal [ integrated.id ], result.map(&:id)
      end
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

      with_singleton_stub(Aicoo::ArticleOpportunityExpectedProfit, :call, ->(*) { OpenStruct.new(expected_profit_yen: 50_000) }) do
        result = ActionCandidateAccessRanking.call(candidates: [ older, latest ], business: @business)

        assert_equal [ latest.id ], result.map(&:id)
      end
    end

    test "does not recommend an integrated action with non positive expected profit" do
      profitable = integrated_candidate(title: "利益が見込める改善", snapshot_id: 908, expected_improvement_score: 20)
      unprofitable = integrated_candidate(title: "費用超過の改善", snapshot_id: 909, expected_improvement_score: 80)

      with_singleton_stub(Aicoo::ArticleOpportunityExpectedProfit, :call, lambda { |record, **|
        OpenStruct.new(expected_profit_yen: record == profitable ? 10_000 : -1_000)
      }) do
        result = ActionCandidateAccessRanking.call(candidates: [ unprofitable, profitable ], business: @business)

        assert_equal [ profitable.id ], result.map(&:id)
      end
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

    def with_singleton_stub(klass, method_name, replacement)
      original = klass.method(method_name)
      klass.define_singleton_method(method_name) { |*args, **kwargs| replacement.call(*args, **kwargs) }
      yield
    ensure
      klass.define_singleton_method(method_name) do |*args, **kwargs, &block|
        original.call(*args, **kwargs, &block)
      end
    end

    def integrated_candidate(title:, snapshot_id:, expected_improvement_score:, article_id: snapshot_id, evidence_available: true)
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
          "opportunity_type" => "ctr_improvement",
          "expected_improvement_score" => expected_improvement_score,
          "estimated_work_hours" => 0.5,
          "execution_brief" => {
            "evidence" => {
              "gsc" => { "available" => evidence_available },
              "ga4" => { "available" => evidence_available },
              "shop_click" => { "available" => evidence_available }
            }
          }
        }
      )
    end
  end
end
