require "test_helper"

module Aicoo
  class ActionCandidateEvidencePresenterTest < ActiveSupport::TestCase
    test "explains the current metric concrete steps target outcome and verification" do
      candidate = ActionCandidate.new(
        title: "検索CTRを改善する",
        description: "表示回数に対してクリックが少ない。",
        evaluation_reason: "metric_rule:ctr_improvement\n表示回数は増加、クリックは停滞しています。",
        expected_profit_yen: 12_000,
        success_probability: 0.4,
        metadata: {
          "candidate_explanation" => {
            "problem" => "表示回数は増加、クリックは停滞しています。",
            "steps" => [ "対象クエリを特定する", "titleとmeta descriptionを変更する" ],
            "measurement" => {
              "source" => "gsc",
              "metric" => "ctr",
              "current" => 0.012,
              "target" => 0.03
            },
            "expected_outcome" => "増えた表示回数を検索クリックへ転換する"
          }
        }
      )

      presenter = ActionCandidateEvidencePresenter.new(candidate)

      assert_equal "CTR: 1.2%", presenter.current_state_label
      assert_equal [ "対象クエリを特定する", "titleとmeta descriptionを変更する" ], presenter.improvement_steps
      assert_equal "CTR: 1.2% → 3.0%", presenter.improvement_transition_label
      assert_includes presenter.expected_outcome_label, "増えた表示回数を検索クリックへ転換する"
      assert_includes presenter.expected_outcome_label, "期待利益 ¥12,000・成功確率 40%"
      assert_equal "GSCのCTRを実行前後で比較", presenter.verification_label
    end

    test "uses a nested evidence item when legacy metadata has no top level current value" do
      candidate = ActionCandidate.new(
        title: "滞在時間を改善する",
        description: "冒頭と見出しを改善する。",
        metadata: {
          "source_metric" => "average_engagement_time_seconds",
          "evidence" => {
            "items" => [
              {
                "source" => "ga4",
                "metric_name" => "average_engagement_time_seconds",
                "current_value" => 42,
                "summary" => "平均滞在時間が短い状態です。"
              }
            ]
          },
          "action_expansion" => {
            "execution_steps" => [ "対象ページを開く", "冒頭文と見出しを改善する" ]
          }
        }
      )

      presenter = ActionCandidateEvidencePresenter.new(candidate)

      assert_equal "平均滞在時間: 42.0秒", presenter.current_state_label
      assert_equal [ "対象ページを開く", "冒頭文と見出しを改善する" ], presenter.improvement_steps
      assert_equal "GA4の平均滞在時間を実行前後で比較", presenter.verification_label
    end

    test "does not invent a target when no measured target exists" do
      candidate = ActionCandidate.new(
        title: "導線を確認する",
        description: "対象ページの導線を確認する。",
        evaluation_reason: "metric_rule:manual_review\n導線の確認が必要です。",
        metadata: {}
      )

      presenter = ActionCandidateEvidencePresenter.new(candidate)

      assert_equal "導線の確認が必要です。", presenter.current_state_label
      assert_equal "改善幅は実行後の計測で確定", presenter.improvement_transition_label
      assert_equal "効果は実行後の実績で確認", presenter.expected_outcome_label
    end

    test "makes a legacy ctr work plan concrete with the saved search keyword" do
      candidate = ActionCandidate.new(
        title: "CTRを改善する",
        action_type: "seo_improvement",
        metadata: {
          "action_expansion" => {
            "target_keyword" => "吸えログ 比較",
            "execution_steps" => [
              "対象ページ 対象ページ を開く",
              "対象KW 吸えログ 比較 の検索意図を確認する",
              "SEOタイトルに主要KWと具体的なエリア・用途を含める"
            ]
          }
        }
      )

      presenter = ActionCandidateEvidencePresenter.new(candidate)

      assert_equal [
        "GSCで検索キーワード「吸えログ 比較」の表示先URLを確認し、そのページを開く",
        "Googleで「吸えログ 比較」を検索し、上位ページの見出しからユーザーが知りたい内容を3点特定する",
        "SEOタイトルに「吸えログ 比較」を自然に1回含め、何が分かるページか伝わる文言へ変更する"
      ], presenter.improvement_steps
    end

    test "translates saved opportunity metrics and keeps expected value evidence actionable" do
      demand_candidate = ActionCandidate.new(
        title: "比較記事を作成する",
        metadata: {
          "source_metric" => "demand_without_supply",
          "evidence" => { "source" => [ "gsc" ], "current_value" => 18, "benchmark_value" => 1 }
        }
      )
      value_candidate = ActionCandidate.new(
        title: "店舗情報を確認する",
        evaluation_reason: "suelog_db: 未確認・古い喫煙情報を検出しました。",
        metadata: {
          "source_metric" => "expected_value_yen",
          "evidence" => { "source" => [ "suelog_db" ], "current_value" => 15_900 }
        }
      )

      demand_presenter = ActionCandidateEvidencePresenter.new(demand_candidate)
      value_presenter = ActionCandidateEvidencePresenter.new(value_candidate)

      assert_equal "未供給需要: 18件", demand_presenter.current_state_label
      assert_equal "未供給需要: 18件 → 1件", demand_presenter.improvement_transition_label
      assert_equal "未確認・古い喫煙情報を検出しました。", value_presenter.current_state_label
      assert_equal "ActionResultの完了件数と実績を確認", value_presenter.verification_label
    end
  end
end
