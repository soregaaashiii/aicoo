module Aicoo
  class ActionCandidateCtrPlanPresenter
    def initialize(action_candidate, evidence_presenter:, ctr_metrics:)
      @action_candidate = action_candidate
      @ctr_metrics = ctr_metrics
      @access_plan = Aicoo::ActionCandidateAccessPlanPresenter.new(
        action_candidate,
        evidence_presenter:
      )
    end

    delegate :target_label, :steps, to: :access_plan

    def current_state_label
      label = "GSC 表示#{formatted_number(ctr_metrics.impressions)}・CTR#{percentage(ctr_metrics.current_ctr)}・平均順位#{formatted_number(ctr_metrics.average_position)}"
      ctr_metrics.impressions < 30 ? "#{label}（表示回数が少なく参考値）" : label
    end

    def improvement_transition_label
      "CTR #{percentage(ctr_metrics.current_ctr)} → #{percentage(ctr_metrics.target_ctr)}（順位別の固定目安） / 予測クリック増 #{formatted_number(ctr_metrics.expected_click_gain)}"
    end

    def completion_label
      period = metadata.dig("execution_brief", "expected_result", "evaluation_period_days").presence || 28
      "#{period}日後にGSCのCTR・クリックを変更前後で比較"
    end

    private

    attr_reader :action_candidate, :ctr_metrics, :access_plan

    def metadata
      @metadata ||= Aicoo::RequestQueryContext.normalized_metadata(action_candidate)
    end

    def percentage(value)
      "#{(value.to_d * 100).round(2).to_s('F').sub(/0+\z/, '').sub(/\.\z/, '')}%"
    end

    def formatted_number(value)
      value.to_d.round(1).to_s("F").sub(/\.0\z/, "")
    end
  end
end
