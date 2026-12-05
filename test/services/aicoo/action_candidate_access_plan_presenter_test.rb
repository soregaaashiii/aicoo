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
  end
end
