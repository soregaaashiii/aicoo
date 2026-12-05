module Aicoo
  class ActionExpansionStepFormatter
    def self.call(step, target_keyword:, target_url: nil)
      new(step, target_keyword:, target_url:).call
    end

    def self.call_all(steps, target_keyword:, target_url: nil)
      Array(steps).map { |step| call(step, target_keyword:, target_url:) }
    end

    def initialize(step, target_keyword:, target_url: nil)
      @step = step.to_s
      @target_keyword = target_keyword.to_s.strip
      @target_url = target_url.to_s.strip
    end

    def call
      return page_open_step(step.match(/\A対象ページ\s+(.+?)\s+を開く\z/)[1]) if step.match?(/\A対象ページ\s+.+?\s+を開く\z/)
      return search_intent_step if step.match?(/\A対象KW\s+.+?\s+の検索意図を確認する\z/)
      return title_rewrite_step if step == "SEOタイトルに主要KWと具体的なエリア・用途を含める"
      return description_rewrite_step if step == "meta descriptionに喫煙情報・エリア情報・行動導線を入れる"
      return introduction_rewrite_step if step == "冒頭文に対象KWとユーザーの探している条件を追記する"

      replace_keyword_terms(step)
    end

    private

    attr_reader :step, :target_keyword, :target_url

    def page_open_step(stored_target)
      concrete_target = target_url.presence || stored_target.presence
      return "#{concrete_target}を開く" if concrete_target.present? && concrete_target != "対象ページ"
      return "GSCで#{keyword_label}の表示先URLを確認し、そのページを開く" if target_keyword.present?

      "GSCで対象ページのURLを確認し、そのページを開く"
    end

    def search_intent_step
      return replace_keyword_terms(step) if target_keyword.blank?

      "Googleで「#{target_keyword}」を検索し、上位ページの見出しからユーザーが知りたい内容を3点特定する"
    end

    def title_rewrite_step
      return "SEOタイトルに主要検索キーワードを含め、ページで分かる内容が伝わる文言へ変更する" if target_keyword.blank?

      "SEOタイトルに「#{target_keyword}」を自然に1回含め、何が分かるページか伝わる文言へ変更する"
    end

    def description_rewrite_step
      return "meta descriptionに主要検索キーワード、ページで分かる内容、クリック後にできることを120文字前後で記載する" if target_keyword.blank?

      "meta descriptionに「#{target_keyword}」を含め、ページで分かる内容とクリック後にできることを120文字前後で記載する"
    end

    def introduction_rewrite_step
      return "冒頭文に検索した人が知りたい条件と、このページで分かる結論を追記する" if target_keyword.blank?

      "冒頭文に「#{target_keyword}」で訪れた人が知りたい条件と、このページで分かる結論を追記する"
    end

    def replace_keyword_terms(value)
      return value.gsub("対象KW", "検索キーワード").gsub("主要KW", "主要検索キーワード") if target_keyword.blank?

      formatted = value.gsub(/対象KW\s+#{Regexp.escape(target_keyword)}\s*/, keyword_label)
      formatted.gsub("対象KW", keyword_label).gsub("主要KW", keyword_label)
    end

    def keyword_label
      "検索キーワード「#{target_keyword}」"
    end
  end
end
