require "test_helper"

module Aicoo
  class ActionCandidateAccessPlanPresenterTest < ActiveSupport::TestCase
    test "turns saved article metadata into a concrete access improvement plan" do
      candidate = ActionCandidate.new(
        title: "「吸えログ 比較」向けの新規記事候補を作成する",
        action_type: "new_article_candidate",
        metadata: {
          "source_metric" => "demand_without_supply",
          "evidence" => {
            "source" => [ "gsc" ],
            "current_value" => 18,
            "benchmark_value" => 1
          },
          "article_candidate" => {
            "search_query" => "吸えログ 比較",
            "search_intent" => "比較したい",
            "recommended_title" => "吸えログと食べログを比較",
            "recommended_url" => "/articles/suelog-comparison",
            "article_outline" => [ "H1 吸えログと食べログを比較", "H2 機能の違い" ],
            "required_data" => [ "比較対象", "内部リンク先" ]
          }
        }
      )
      evidence = ActionCandidateEvidencePresenter.new(candidate)

      presenter = ActionCandidateAccessPlanPresenter.new(candidate, evidence_presenter: evidence)

      assert_equal "検索語「吸えログ 比較」 / 新規記事 /articles/suelog-comparison", presenter.target_label
      assert_equal [
        "「吸えログ 比較」の検索意図「比較したい」に答える記事を、タイトル「吸えログと食べログを比較」で作成する",
        "見出しに H1 吸えログと食べログを比較 / H2 機能の違い を入れる",
        "比較対象・内部リンク先を揃えるうえで、/articles/suelog-comparisonで公開する"
      ], presenter.steps
      assert_equal "/articles/suelog-comparisonの公開を確認し、GSCの未供給需要を実行前後で比較", presenter.completion_label
    end

    test "adds a saved target to existing improvement steps" do
      candidate = ActionCandidate.new(
        title: "検索CTRを改善する",
        action_type: "seo_improvement",
        metadata: {
          "target_url" => "/areas/shibuya",
          "candidate_explanation" => {
            "steps" => [ "titleとmeta descriptionを変更する", "変更前後を記録する" ],
            "measurement" => { "source" => "gsc", "metric" => "ctr" }
          }
        }
      )
      evidence = ActionCandidateEvidencePresenter.new(candidate)

      presenter = ActionCandidateAccessPlanPresenter.new(candidate, evidence_presenter: evidence)

      assert_equal "/areas/shibuya", presenter.target_label
      assert_equal [
        "/areas/shibuyaを対象に、titleとmeta descriptionを変更する",
        "変更前後を記録する"
      ], presenter.steps
      assert_equal "GSCのCTRを実行前後で比較", presenter.completion_label
    end

    test "states the missing target without inventing one" do
      candidate = ActionCandidate.new(
        title: "既存ページのSEOを改善する",
        action_type: "seo_improvement",
        metadata: {}
      )
      evidence = ActionCandidateEvidencePresenter.new(candidate)

      presenter = ActionCandidateAccessPlanPresenter.new(candidate, evidence_presenter: evidence)

      assert_equal "対象ページ・検索語を特定する", presenter.target_label
      assert_equal "対象ページまたは検索語を1件特定する", presenter.steps.first
      assert_includes presenter.steps, "既存ページのSEOを改善する"
    end

    test "uses the integrated snapshot target and recommendations without legacy query expansion" do
      candidate = ActionCandidate.new(
        title: "梅田の記事のtitleを改善する",
        action_type: "article_update",
        metadata: {
          "value_model_name" => Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME,
          "analysis_source" => "article_analytics_snapshot",
          "article_path" => "/articles/umeda-smoking",
          "execution_brief" => {
            "target" => {
              "article_title" => "梅田で喫煙できる居酒屋",
              "article_path" => "/articles/umeda-smoking",
              "target_url" => "https://suelog.jp/articles/umeda-smoking"
            },
            "current_state" => {
              "impressions" => 1200,
              "ctr" => 0.0125,
              "pageviews" => 400,
              "active_users" => 320,
              "shop_clicks" => 45
            },
            "evidence" => {
              "gsc" => { "available" => true },
              "ga4" => { "available" => true },
              "shop_click" => { "available" => true }
            },
            "recommended_changes" => [
              { "instruction" => "実際の主要クエリに合わせてtitleとmeta descriptionを見直す。" }
            ],
            "expected_result" => {
              "expected_improvement_score" => 42.5,
              "expected_click_gain" => 18,
              "evaluation_period_days" => 28
            }
          },
          "action_expansion" => {
            "execution_steps" => [ "対象KW 吸えログ 比較 の検索意図を確認する" ]
          }
        }
      )
      evidence = ActionCandidateEvidencePresenter.new(candidate)

      access_metrics = ActionCandidateAccessRanking::Metrics.new(35.6, 22.9, "PV", "gsc_ga4_access_growth")
      presenter = ActionCandidateAccessPlanPresenter.new(
        candidate,
        evidence_presenter: evidence,
        access_metrics:
      )

      assert_equal "梅田で喫煙できる居酒屋 / https://suelog.jp/articles/umeda-smoking", presenter.target_label
      assert_equal [ "実際の主要クエリに合わせてtitleとmeta descriptionを見直す。" ], presenter.steps
      assert_equal "GSC 表示1200・CTR1.25% / GA4 PV400・利用者320", presenter.current_state_label
      assert_equal "予測アクセス増 22.9PV", presenter.improvement_transition_label
      assert_equal "28日後にGSC・GA4を変更前後で比較", presenter.completion_label
      refute_includes presenter.steps.join(" "), "吸えログ 比較"
    end
  end
end
