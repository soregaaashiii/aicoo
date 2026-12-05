module Aicoo
  class ActionCandidateAccessRanking
    Metrics = Data.define(
      :expected_profit_yen,
      :expected_hourly_value_yen,
      :expected_improvement_score,
      :ranking_source
    )

    ACCESS_ACTION_TYPES = %w[
      seo_article
      seo_improvement
      new_article_candidate
      article_create
      article_update
      serp_research
    ].freeze
    ACCESS_OPPORTUNITY_TYPES = %w[
      demand_without_asset
      demand_without_supply
      high_impression_low_ctr
      rank_11_20_gap
      near_win_position
      asset_without_traffic
      asset_missing
      weak_existing_asset
      supply_gap
      pv_maximization
      ctr_improvement
      rank_improvement
      internal_link_addition
      same_theme_new_article
      search_intent_analysis
    ].freeze
    ACCESS_SOURCE_METRICS = %w[
      impressions
      clicks
      ctr
      average_position
      asset_traffic
      pv_growth_signal
      ctr_improvement_signal
    ].freeze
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
          access_growth?(candidate) &&
          Aicoo::ActionCandidateRankingGuard.rejection_reason(candidate, business:).blank?
      end
      integrated = eligible.select do |candidate|
        integrated_article_opportunity?(candidate) && integrated_evidence_available?(candidate)
      end
      using_integrated_ranking = integrated.any?
      ranked = using_integrated_ranking ? latest_integrated_candidates(integrated) : eligible

      @article_profit_context = Aicoo::ArticleOpportunityExpectedProfit::Context.new(
        ranked.select { |candidate| integrated_article_opportunity?(candidate) }
      )
      ranked = ranked.select { |candidate| metrics_for(candidate).expected_profit_yen.positive? } if using_integrated_ranking
      ranked.sort_by { |candidate| ranking_key(candidate) }
    end

    def metrics_for(candidate)
      @metrics_by_candidate_id[candidate.id] ||= build_metrics(candidate)
    end

    private

    attr_reader :candidates, :business

    def active?(candidate)
      !ActionCandidate::INACTIVE_STATUSES.include?(candidate.status)
    end

    def access_growth?(candidate)
      metadata = candidate.metadata.to_h.deep_stringify_keys

      ACCESS_ACTION_TYPES.include?(candidate.action_type) ||
        candidate.generation_source == "traffic_channel" ||
        ACCESS_OPPORTUNITY_TYPES.include?(opportunity_type(metadata)) ||
        ACCESS_SOURCE_METRICS.include?(metadata["source_metric"].to_s)
    end

    def opportunity_type(metadata)
      metadata["opportunity_type"].presence ||
        metadata["issue_key"].presence ||
        metadata.dig("opportunity", "opportunity_type").presence
    end

    def ranking_key(candidate)
      metrics = metrics_for(candidate)
      [
        -metrics.expected_profit_yen.to_d,
        -metrics.expected_improvement_score.to_d,
        -candidate.final_score.to_d,
        -metrics.expected_hourly_value_yen.to_d,
        -candidate.id.to_i
      ]
    end

    def build_metrics(candidate)
      return saved_metrics(candidate) unless integrated_article_opportunity?(candidate)

      attach_business(candidate)
      profit = Aicoo::ArticleOpportunityExpectedProfit.call(candidate, context: @article_profit_context)
      hours = candidate.metadata.to_h["estimated_work_hours"].to_d
      Metrics.new(
        profit.expected_profit_yen.to_d,
        hours.positive? ? (profit.expected_profit_yen.to_d / hours).round : 0.to_d,
        candidate.metadata.to_h["expected_improvement_score"].to_d,
        Aicoo::ArticleOpportunityExpectedProfit::MODEL_NAME
      )
    rescue StandardError => e
      Rails.logger.warn(
        "[Aicoo::ActionCandidateAccessRanking] integrated valuation fallback " \
          "candidate_id=#{candidate.id} #{e.class}: #{e.message}"
      )
      saved_metrics(candidate)
    end

    def saved_metrics(candidate)
      Metrics.new(
        candidate.expected_profit_yen.to_d,
        candidate.expected_hourly_value_yen.to_d,
        candidate.metadata.to_h["expected_improvement_score"].to_d,
        "saved_action_candidate_score"
      )
    end

    def attach_business(candidate)
      return unless business && candidate.business_id == business.id

      association = candidate.association(:business)
      association.target = business
      association.loaded!
    end

    def integrated_article_opportunity?(candidate)
      metadata = candidate.metadata.to_h
      metadata["value_model_name"].to_s == Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME &&
        metadata["analysis_source"].to_s == "article_analytics_snapshot" &&
        metadata["snapshot_id"].present? &&
        metadata["expected_improvement_score"].present?
    end

    def integrated_evidence_available?(candidate)
      metadata = candidate.metadata.to_h
      evidence = metadata.dig("execution_brief", "evidence").presence || metadata["evidence"]
      evidence = evidence.to_h

      %w[gsc ga4 shop_click].any? { |source| evidence.dig(source, "available") == true }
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
  end
end
