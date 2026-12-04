require "test_helper"

module Aicoo
  class ActionDecisionEngineTest < ActiveSupport::TestCase
    setup do
      @business = businesses(:cards)
      @business.update!(
        name: "Generic Test Business",
        metadata: {
          "capabilities" => {
            "has_articles" => true,
            "has_lp" => true,
            "conversion_events" => [ "signup" ],
            "assets" => [
              {
                "asset_type" => "articles",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 90,
                "historical_success_rate" => 0.45,
                "expected_roi" => 1.4,
                "required_data" => [ "gsc" ]
              },
              {
                "asset_type" => "comparison_pages",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 60,
                "historical_success_rate" => 0.55,
                "expected_roi" => 2.0,
                "required_data" => [ "gsc", "serp" ]
              },
              {
                "asset_type" => "landing_pages",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 120,
                "historical_success_rate" => 0.35,
                "expected_roi" => 1.2,
                "required_data" => [ "ga4" ]
              }
            ]
          }
        }
      )
    end

    test "enumerates actions from opportunity and business knowledge" do
      decision = Aicoo::ActionDecisionEngine.call(
        opportunity_for(
          opportunity_type: "demand_without_asset",
          target: { "label" => "「Vault 名刺管理 比較」", "query" => "Vault 名刺管理 比較" }
        )
      )

      assert decision.valid?
      assert_includes decision.candidates.map(&:asset_type), "articles"
      assert_includes decision.candidates.map(&:asset_type), "comparison_pages"
      assert_operator decision.candidates.size, :>, 2
      assert_equal "comparison_pages", decision.selected.asset_type
      assert_equal "「Vault 名刺管理 比較」向けの比較ページを1本作成する", decision.concrete_task
      assert_no_match(/検索需要があるテーマ/, decision.concrete_task)
      assert_equal "content_creation", decision.execution_mode
      assert_equal "comparison_page_creation", decision.selected.strategy_type
      assert decision.to_metadata.dig("strategy_ranking", "adopted").present?
      assert_not_empty decision.to_metadata.dig("strategy_ranking", "rejected")
      assert_includes decision.to_metadata.dig("strategy_ranking", "selection_reason"), "採用"
    end

    test "uses expected value time success rate and roi to choose the best action" do
      decision = Aicoo::ActionDecisionEngine.call(
        opportunity_for(
          opportunity_type: "demand_without_asset",
          target: { "label" => "「料金 比較」", "query" => "料金 比較" },
          expected_value_yen: 10_000,
          expected_hours: 2,
          success_probability: 0.4
        )
      )

      selected = decision.selected

      assert_equal "comparison_pages", selected.asset_type
      assert selected.expected_profit_yen > 10_000
      assert_operator selected.score, :>, 0
      assert_equal "low", selected.risk
      assert selected.implementation_complexity.positive?
      assert selected.to_metadata.key?("roi")
    end

    test "conversion gap becomes a concrete cta action" do
      @business.update!(
        metadata: {
          "capabilities" => {
            "has_lp" => true,
            "conversion_events" => [ "signup" ],
            "assets" => [
              {
                "asset_type" => "cta",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 30,
                "historical_success_rate" => 0.5,
                "expected_roi" => 1.8
              },
              {
                "asset_type" => "internal_links",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 50,
                "historical_success_rate" => 0.35,
                "expected_roi" => 1.2
              }
            ]
          }
        }
      )

      decision = Aicoo::ActionDecisionEngine.call(
        opportunity_for(
          opportunity_type: "traffic_without_conversion",
          target: { "label" => "流入上位ページ", "amount" => 5 },
          required_resources: { "conversion_events" => [ "signup" ] }
        )
      )

      assert decision.valid?
      assert_includes decision.candidates.map(&:asset_type), "cta"
      assert_includes decision.candidates.map(&:strategy_type), "cta_addition"
      assert_includes decision.candidates.map(&:strategy_type), "internal_link_addition"
      assert_match(/流入上位5ページ/, decision.concrete_task)
      assert_operator decision.candidates.size, :>, 1
    end

    test "search intent validation wins before a branded article candidate" do
      decision = Aicoo::ActionDecisionEngine.call(
        opportunity_for(
          opportunity_type: "high_impression_low_ctr",
          target: { "label" => "Generic Test Business 比較", "query" => "Generic Test Business 比較" },
          issue_metadata: {
            "work_type" => "search_intent_analysis",
            "concrete_task" => "「Generic Test Business 比較」の検索意図と比較対象を確認する"
          },
          issue_action_type: "new_article_candidate"
        )
      )

      assert decision.valid?
      assert_equal "search_intent_analysis", decision.selected.strategy_type
      assert_equal "owner_tasks", decision.selected.asset_type
      assert_includes decision.concrete_task, "検索意図と比較対象を確認"
      assert_no_match(/新規記事候補/, decision.concrete_task)
    end

    test "verification gap carries concrete shops and individual execution units" do
      @business.update!(
        metadata: {
          "capabilities" => {
            "assets" => [
              {
                "asset_type" => "listings",
                "can_create" => true,
                "can_update" => true,
                "estimated_minutes" => 45,
                "historical_success_rate" => 0.5,
                "expected_roi" => 1.0
              }
            ]
          }
        }
      )
      plan = verification_plan

      plan_class = ShopQualityVerificationPlan
      original_build = plan_class.method(:build)
      plan_class.define_singleton_method(:build) { |**| plan }

      begin
        decision = Aicoo::ActionDecisionEngine.call(
          opportunity_for(
            opportunity_type: "verification_gap",
            target: { "label" => "吸えログ 比較", "query" => "吸えログ 比較", "amount" => 15 }
          )
        )
      ensure
        plan_class.define_singleton_method(:build) { |*args, **kwargs, &block| original_build.call(*args, **kwargs, &block) }
      end

      assert decision.valid?
      assert_equal plan.title, decision.concrete_task
      assert_equal 15, decision.execution_units.size
      assert_equal "shop", decision.target_type
      assert_equal "確認対象1の喫煙情報を確認する", decision.execution_units.first.fetch("label")
      saved_plan = decision.selected.required_resources.fetch("quality_verification_plan")
      assert_equal plan.target_shop_ids, saved_plan.fetch("target_shop_ids")
      assert_equal 15, saved_plan.fetch("target_count")
    end

    private

    def verification_plan
      targets = (1..15).map do |id|
        ShopQualityVerificationPlan::Target.new(
          id: id.to_s,
          name: "確認対象#{id}",
          area: "梅田",
          genre: "居酒屋",
          reason: "喫煙情報が未確認",
          public_url: "https://suelog.jp/shops/#{id}",
          admin_url: "https://suelog.jp/panel_8m4k/shops/#{id}/edit"
        )
      end
      ShopQualityVerificationPlan.new(
        business_name: @business.name,
        query: "吸えログ 比較",
        targets: targets,
        completed_shop_ids: [],
        started_at: Time.zone.parse("2026-12-01 09:00:00")
      )
    end

    def opportunity_for(opportunity_type:, target:, expected_value_yen: 20_000, expected_hours: 1.5, success_probability: 0.4,
                        required_resources: {}, issue_metadata: {}, issue_action_type: "seo_improvement")
      issue = Aicoo::BusinessAnalyzers::BaseAnalyzer::Issue.new(
        key: opportunity_type,
        title: "Analyzer intermediate result",
        description: "Intermediate analysis",
        action_type: issue_action_type,
        quantity: target["amount"] || 1,
        unit: "件",
        why: "データ上の改善余地があるため",
        expected_effect: "期待効果あり",
        expected_value_yen:,
        success_probability:,
        strategic_value_score: 40,
        risk_reduction_score: 20,
        expected_hours:,
        confidence_score: 50,
        metadata: { "opportunity_type" => opportunity_type, "target_identifier" => target["label"] }.merge(issue_metadata)
      )

      Aicoo::OpportunityEngine::Opportunity.new(
        key: opportunity_type,
        business: @business,
        source_analyzer: "test",
        opportunity_type:,
        target:,
        reason: issue.why,
        expected_value_yen:,
        expected_hours:,
        success_probability:,
        confidence: 50,
        execution_mode: "content_creation",
        required_resources:,
        supporting_metrics: { "source" => [ "gsc" ] },
        source_issue: issue
      )
    end
  end
end
