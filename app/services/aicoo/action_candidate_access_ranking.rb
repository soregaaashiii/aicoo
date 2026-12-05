module Aicoo
  class ActionCandidateAccessRanking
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
    def self.call(candidates:)
      new(candidates:).call
    end

    def initialize(candidates:)
      @candidates = candidates
    end

    def call
      candidates.select { |candidate| active?(candidate) && access_growth?(candidate) }
    end

    private

    attr_reader :candidates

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

  end
end
