require "test_helper"

module Aicoo
  class ActionCandidateCtrPlanPresenterTest < ActiveSupport::TestCase
    test "explains the ctr target additional clicks and gsc verification" do
      candidate = ActionCandidate.new(
        title: "梅田の記事のCTRを改善する",
        action_type: "article_update",
        metadata: {
          "value_model_name" => Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME,
          "analysis_source" => "article_analytics_snapshot",
          "article_path" => "/articles/umeda-smoking",
          "execution_brief" => {
            "target" => {
              "article_title" => "梅田で喫煙できる居酒屋",
              "target_url" => "https://suelog.jp/articles/umeda-smoking"
            },
            "recommended_changes" => [
              { "instruction" => "主要クエリに合わせてtitleとmeta descriptionを見直す。" }
            ],
            "expected_result" => { "evaluation_period_days" => 21 }
          }
        }
      )
      evidence = ActionCandidateEvidencePresenter.new(candidate)
      metrics = ActionCandidateCtrRanking::Metrics.new(0.01.to_d, 0.03.to_d, 0.02.to_d, 2_000.to_d, 40.to_d, 8.to_d, "gsc_ctr_improvement")

      presenter = ActionCandidateCtrPlanPresenter.new(
        candidate,
        evidence_presenter: evidence,
        ctr_metrics: metrics
      )

      assert_equal "梅田で喫煙できる居酒屋 / https://suelog.jp/articles/umeda-smoking", presenter.target_label
      assert_equal [ "主要クエリに合わせてtitleとmeta descriptionを見直す。" ], presenter.steps
      assert_equal "GSC 表示2000・CTR1%・平均順位8", presenter.current_state_label
      assert_equal "CTR 1% → 3%（順位別の固定目安） / 予測クリック増 40", presenter.improvement_transition_label
      assert_equal "21日後にGSCのCTR・クリックを変更前後で比較", presenter.completion_label
    end
  end
end
