module Aicoo
  class ActionCandidateAccessPlanPresenter
    def initialize(action_candidate, evidence_presenter:)
      @action_candidate = action_candidate
      @evidence_presenter = evidence_presenter
    end

    def target_label
      parts = []
      parts << "検索語「#{search_query}」" if search_query.present?
      parts << "新規記事 #{recommended_url}" if article_candidate? && recommended_url.present?
      return parts.join(" / ") if parts.any?

      stored_target.presence || "対象ページ・検索語を特定する"
    end

    def steps(limit: 3)
      source = article_candidate? ? article_steps : existing_steps
      source.compact_blank.uniq.first(limit)
    end

    def completion_label
      check = evidence_presenter.verification_label
      return check unless article_candidate? && recommended_url.present?

      "#{recommended_url}の公開を確認し、#{check}"
    end

    private

    attr_reader :action_candidate, :evidence_presenter

    def metadata
      @metadata ||= Aicoo::RequestQueryContext.normalized_metadata(action_candidate)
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
