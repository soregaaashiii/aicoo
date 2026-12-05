module Aicoo
  class ActionCandidateCtrRanking
    Metrics = Data.define(
      :current_ctr,
      :target_ctr,
      :ctr_gap,
      :impressions,
      :expected_click_gain,
      :average_position,
      :ranking_source
    )

    def self.call(candidates:, business: nil)
      new(candidates:, business:).call
    end

    def initialize(candidates:, business: nil)
      @candidates = candidates
      @business = business
      @metrics_by_candidate_id = {}
    end

    def call
      eligible = candidates.select do |candidate|
        active?(candidate) &&
          ctr_improvement?(candidate) &&
          gsc_evidence_available?(candidate) &&
          Aicoo::ActionCandidateRankingGuard.rejection_reason(candidate, business:).blank?
      end

      latest_integrated_candidates(eligible)
        .select { |candidate| ctr_improvement_available?(metrics_for(candidate)) }
        .sort_by { |candidate| ranking_key(candidate) }
    end

    def metrics_for(candidate)
      @metrics_by_candidate_id[candidate.id] ||= build_metrics(candidate)
    end

    private

    attr_reader :candidates, :business

    def active?(candidate)
      !ActionCandidate::INACTIVE_STATUSES.include?(candidate.status)
    end

    def ctr_improvement?(candidate)
      metadata = candidate.metadata.to_h
      metadata["value_model_name"].to_s == Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME &&
        metadata["analysis_source"].to_s == "article_analytics_snapshot" &&
        metadata["snapshot_id"].present? &&
        metadata["opportunity_type"].to_s == "ctr_improvement"
    end

    def gsc_evidence_available?(candidate)
      gsc_evidence(candidate)["available"] == true
    end

    def build_metrics(candidate)
      gsc = gsc_evidence(candidate)
      current_ctr = normalize_rate(gsc["ctr"])
      position = decimal(gsc["average_position"])
      impressions = decimal(gsc["impressions"])
      target = target_ctr(position)
      gap = [ target - current_ctr, 0.to_d ].max

      Metrics.new(
        current_ctr,
        target,
        gap,
        impressions,
        (impressions * gap).round(1),
        position,
        "gsc_ctr_improvement"
      )
    end

    def ctr_improvement_available?(metrics)
      metrics.impressions.positive? &&
        metrics.average_position.positive? &&
        metrics.ctr_gap.positive? &&
        metrics.expected_click_gain.positive?
    end

    def ranking_key(candidate)
      metrics = metrics_for(candidate)
      [
        -metrics.expected_click_gain,
        -metrics.ctr_gap,
        -metrics.impressions,
        -candidate.id.to_i
      ]
    end

    def latest_integrated_candidates(candidates)
      candidates
        .group_by { |candidate| integrated_candidate_key(candidate) }
        .values
        .map do |duplicates|
          duplicates.max_by do |candidate|
            metadata = candidate.metadata.to_h
            [ metadata["snapshot_id"].to_i, candidate.id.to_i ]
          end
        end
    end

    def integrated_candidate_key(candidate)
      metadata = candidate.metadata.to_h
      target = metadata["article_id"].presence || metadata["article_path"].presence || candidate.id
      [ candidate.business_id, target.to_s, metadata["opportunity_type"].to_s ]
    end

    def gsc_evidence(candidate)
      metadata = candidate.metadata.to_h.deep_stringify_keys
      evidence = metadata.dig("execution_brief", "evidence").presence || metadata["evidence"]
      evidence.to_h.deep_stringify_keys.fetch("gsc", {}).to_h
    end

    def target_ctr(position)
      return 0.to_d unless position.positive?
      return 0.04.to_d if position <= 5
      return 0.03.to_d if position <= 10
      return 0.02.to_d if position <= 20

      0.012.to_d
    end

    def normalize_rate(value)
      rate = decimal(value)
      rate > 1 ? rate / 100 : rate
    end

    def decimal(value)
      value.to_s.delete(",").to_d
    end
  end
end
