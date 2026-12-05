module Aicoo
  class ActionCandidateAccessRanking
    Metrics = Data.define(
      :access_growth_score,
      :expected_access_gain,
      :expected_access_gain_unit,
      :ranking_source
    )

    INTEGRATED_ACCESS_OPPORTUNITY_TYPES = %w[
      ctr_improvement
      rank_improvement
      internal_link_addition
      content_update
    ].freeze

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
      ranked = if integrated.any?
        new_articles = eligible.select do |candidate|
          new_article_candidate?(candidate) && !integrated_article_opportunity?(candidate)
        end
        latest_integrated_candidates(integrated) + new_articles
      else
        eligible
      end
      ranked = ranked.select { |candidate| access_metrics_present?(metrics_for(candidate)) }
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
      if integrated_article_opportunity?(candidate)
        return INTEGRATED_ACCESS_OPPORTUNITY_TYPES.include?(opportunity_type(metadata))
      end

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
        -metrics.expected_access_gain.to_d,
        -metrics.access_growth_score.to_d,
        -candidate.id.to_i
      ]
    end

    def build_metrics(candidate)
      return saved_metrics(candidate) unless integrated_article_opportunity?(candidate)

      metadata = candidate.metadata.to_h.deep_stringify_keys
      evidence = metadata.dig("execution_brief", "evidence").presence || metadata["evidence"]
      evidence = evidence.to_h.deep_stringify_keys
      gsc = evidence.fetch("gsc", {}).to_h
      ga4 = evidence.fetch("ga4", {}).to_h
      expected_gain, unit = expected_access_gain(metadata, gsc, ga4)

      Metrics.new(
        access_growth_score(gsc, ga4),
        expected_gain,
        unit,
        "gsc_ga4_access_growth"
      )
    end

    def saved_metrics(candidate)
      metadata = candidate.metadata.to_h.deep_stringify_keys
      expected_gain = first_present(
        metadata["expected_access_gain"],
        metadata["expected_click_gain"],
        metadata["potential_clicks"],
        metadata["expected_pv"],
        metadata.dig("article_candidate", "expected_pv"),
        metadata.dig("execution_brief", "expected_result", "expected_click_gain")
      )
      access_score = first_present(
        metadata["access_growth_score"],
        metadata["search_demand_score"],
        metadata["traffic_opportunity_score"]
      )

      Metrics.new(
        decimal(access_score),
        decimal(expected_gain),
        expected_gain.present? ? expected_access_gain_unit(metadata) : nil,
        "saved_access_signal"
      )
    end

    def expected_access_gain_unit(metadata)
      return metadata["expected_access_gain_unit"] if metadata["expected_access_gain_unit"].present?
      return "PV" if metadata["expected_pv"].present? || metadata.dig("article_candidate", "expected_pv").present?

      "アクセス"
    end

    def access_metrics_present?(metrics)
      metrics.access_growth_score.positive? || metrics.expected_access_gain.positive?
    end

    def integrated_article_opportunity?(candidate)
      metadata = candidate.metadata.to_h
      metadata["value_model_name"].to_s == Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME &&
        metadata["analysis_source"].to_s == "article_analytics_snapshot" &&
        metadata["snapshot_id"].present? &&
        metadata["expected_improvement_score"].present?
    end

    def new_article_candidate?(candidate)
      metadata = candidate.metadata.to_h
      candidate.action_type.to_s.in?(%w[seo_article new_article_candidate article_create]) ||
        metadata["work_type"].to_s.in?(%w[new_article article_create])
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

    def access_growth_score(gsc, ga4)
      impressions = decimal(gsc["impressions"])
      query_count = decimal(gsc["query_count"])
      position = decimal(gsc["average_position"])
      ctr = normalize_rate(gsc["ctr"])
      pageviews = decimal(ga4["pageviews"])
      active_users = decimal(ga4["active_users"])
      target = target_ctr(position)

      weighted = (clamp(impressions / 3_000, 0, 1) * 0.35) +
        (rank_demand_component(position) * 0.20) +
        ((target.positive? ? clamp((target - ctr) / target, 0, 1) : 0.to_d) * 0.15) +
        (clamp(query_count / 8, 0, 1) * 0.10) +
        (clamp(pageviews / 1_000, 0, 1) * 0.15) +
        (clamp(active_users / 500, 0, 1) * 0.05)

      (weighted * 100).round(1)
    end

    def expected_access_gain(metadata, gsc, ga4)
      opportunity = opportunity_type(metadata)
      if opportunity == "internal_link_addition"
        return [ (decimal(ga4["pageviews"]) * 0.10).round(1), "PV" ]
      end

      stored = metadata.dig("execution_brief", "expected_result", "expected_click_gain")
      return [ decimal(stored).round(1), "クリック" ] if stored.present?

      impressions = decimal(gsc["impressions"])
      position = decimal(gsc["average_position"])
      ctr = normalize_rate(gsc["ctr"])
      gain = impressions * [ target_ctr(position) - ctr, 0.to_d ].max
      [ gain.round(1), "クリック" ]
    end

    def rank_demand_component(position)
      return 1.to_d if position.between?(11, 20)
      return 0.65.to_d if position > 5 && position <= 10
      return 0.55.to_d if position > 20 && position <= 30
      return 0.25.to_d if position > 30 && position <= 50
      return 0.08.to_d if position.positive?

      0.to_d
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

    def clamp(value, min, max)
      [ [ decimal(value), min.to_d ].max, max.to_d ].min
    end

    def decimal(value)
      value.to_s.delete(",").to_d
    end

    def first_present(*values)
      values.find(&:present?)
    end
  end
end
