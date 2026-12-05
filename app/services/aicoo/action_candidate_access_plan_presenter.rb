module Aicoo
  class ActionCandidateAccessPlanPresenter
    def initialize(action_candidate, evidence_presenter:, access_metrics: nil)
      @action_candidate = action_candidate
      @evidence_presenter = evidence_presenter
      @access_metrics = access_metrics
    end

    def target_label
      return integrated_target_label if integrated_article_opportunity?

      parts = []
      parts << "検索語「#{search_query}」" if search_query.present?
      parts << "新規記事 #{recommended_url}" if article_candidate? && recommended_url.present?
      return parts.join(" / ") if parts.any?

      stored_target.presence || "対象ページ・検索語を特定する"
    end

    def steps(limit: 3)
      return integrated_steps.first(limit) if integrated_article_opportunity?

      source = article_candidate? ? article_steps : existing_steps
      source.compact_blank.uniq.first(limit)
    end

    def completion_label
      return integrated_completion_label if integrated_article_opportunity?

      check = evidence_presenter.verification_label
      return check unless article_candidate? && recommended_url.present?

      "#{recommended_url}の公開を確認し、#{check}"
    end

    def current_state_label
      return evidence_presenter.current_state_label unless integrated_article_opportunity?

      state = execution_brief.fetch("current_state", {}).to_h
      parts = []
      parts << "GSC 表示#{state['impressions']}・CTR#{percentage(state['ctr'])}" if integrated_source_available?("gsc")
      parts << "GA4 PV#{state['pageviews']}・利用者#{state['active_users']}" if integrated_source_available?("ga4")
      parts.compact_blank.join(" / ").presence || "保存済み実績を統合して評価"
    end

    def improvement_transition_label
      return evidence_presenter.improvement_transition_label unless integrated_article_opportunity?
      if access_metrics&.expected_access_gain_unit.present?
        return "予測アクセス増 #{formatted_access_gain}#{access_metrics.expected_access_gain_unit}"
      end

      expected = execution_brief.fetch("expected_result", {}).to_h
      parts = []
      parts << "予測アクセス増 #{expected['expected_click_gain']}クリック" if expected["expected_click_gain"].present?
      parts.join(" / ").presence || "アクセス増加をGSC・GA4で確認"
    end

    private

    attr_reader :action_candidate, :evidence_presenter, :access_metrics

    def formatted_access_gain
      access_metrics.expected_access_gain.to_d.round(1).to_s("F").sub(/\.0\z/, "")
    end

    def metadata
      @metadata ||= Aicoo::RequestQueryContext.normalized_metadata(action_candidate)
    end

    def integrated_article_opportunity?
      metadata["value_model_name"].to_s == Aicoo::ArticleOpportunityAnalyzer::SnapshotRunner::MODEL_NAME &&
        metadata["analysis_source"].to_s == "article_analytics_snapshot"
    end

    def execution_brief
      @execution_brief ||= metadata.fetch("execution_brief", {}).to_h.deep_stringify_keys
    end

    def integrated_target_label
      target = execution_brief.fetch("target", {}).to_h
      title = target["article_title"].presence || action_candidate.title
      path = target["target_url"].presence || target["article_path"].presence || metadata["article_path"].presence
      [ title, path ].compact_blank.join(" / ")
    end

    def integrated_steps
      instructions = Array(execution_brief["recommended_changes"]).filter_map do |change|
        change.to_h["instruction"].presence
      end
      instructions.presence || [ "#{integrated_target_label}の保存済み実績を確認する", action_candidate.title ]
    end

    def integrated_completion_label
      sources = {
        "gsc" => "GSC",
        "ga4" => "GA4"
      }.filter_map { |source, label| label if integrated_source_available?(source) }
      period = execution_brief.dig("expected_result", "evaluation_period_days").presence || 28
      "#{period}日後に#{sources.join('・')}を変更前後で比較"
    end

    def integrated_source_available?(source)
      execution_brief.dig("evidence", source, "available") == true
    end

    def percentage(value)
      return "-" if value.blank?

      "#{(value.to_d * 100).round(2)}%"
    end

    def article_candidate
      @article_candidate ||= metadata.fetch("article_candidate", {}).to_h.deep_stringify_keys
    end

    def article_candidate?
      article_candidate.present? || action_candidate.action_type == "new_article_candidate"
    end

    def search_query
      article_candidate["search_query"].presence ||
        metadata["search_query"].presence ||
        metadata["query"].presence ||
        metadata.dig("evidence", "query").presence
    end

    def recommended_url
      article_candidate["recommended_url"].presence ||
        path_from_slug(article_candidate["recommended_url_slug"])
    end

    def path_from_slug(slug)
      "/articles/#{slug}" if slug.present?
    end

    def stored_target
      target = evidence_presenter.target_label
      return target unless target == "未特定"

      metadata["target_url"].presence ||
        metadata["planned_url"].presence ||
        metadata["detected_target_url"].presence ||
        metadata.dig("action_expansion", "target_url").presence ||
        metadata.dig("action_expansion", "target").presence
    end

    def article_steps
      query = search_query.presence || "対象検索語"
      title = article_candidate["recommended_title"].presence || action_candidate.title
      intent = article_candidate["search_intent"].presence
      outline = Array(article_candidate["article_outline"]).compact_blank.first(4)
      required_data = Array(article_candidate["required_data"]).compact_blank

      [
        intent.present? ? "「#{query}」の検索意図「#{intent}」に答える記事を、タイトル「#{title}」で作成する" : "「#{query}」に答える記事を、タイトル「#{title}」で作成する",
        outline.any? ? "見出しに #{outline.join(' / ')} を入れる" : nil,
        article_delivery_step(required_data)
      ]
    end

    def article_delivery_step(required_data)
      tasks = []
      tasks << "#{required_data.join('・')}を揃える" if required_data.any?
      tasks << "#{recommended_url}で公開する" if recommended_url.present?
      tasks.presence&.join("うえで、") || "公開URLと変更内容をActionResultに記録する"
    end

    def existing_steps
      source = evidence_presenter.improvement_steps(limit: 3)
      return fallback_steps if source.blank?
      return [ "対象ページまたは検索語を1件特定する", *source ].first(3) if stored_target.blank?
      return source if source.any? { |step| step.include?(stored_target.to_s) }

      [ "#{stored_target}を対象に、#{source.first}", *source.drop(1) ]
    end

    def fallback_steps
      [
        "対象ページまたは検索語を1件特定する",
        action_candidate.title,
        "変更内容と対象URLをActionResultに記録する"
      ]
    end
  end
end
