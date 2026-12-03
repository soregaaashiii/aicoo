module Aicoo
  class ShopQualityVerificationPlan
    METRIC_RULE = "shop_quality_verification".freeze
    TARGET_COUNT = 15
    PUBLIC_BASE_URL = "https://suelog.jp".freeze
    VERIFICATION_FIELDS = [
      "喫煙可否",
      "紙タバコ・加熱式タバコの区分",
      "席で喫煙できるか・喫煙所のみか",
      "最終確認日"
    ].freeze

    Target = Data.define(:id, :name, :area, :genre, :reason, :public_url, :admin_url) do
      def to_h
        {
          "id" => id.to_s,
          "name" => name,
          "area" => area,
          "genre" => genre,
          "reason" => reason,
          "public_url" => public_url,
          "admin_url" => admin_url
        }.compact
      end
    end

    attr_reader :business_name, :query, :targets, :completed_shop_ids, :started_at, :completed_at

    class << self
      def build(business:, query:, limit: TARGET_COUNT, shops: nil, started_at: Time.current)
        return unless shops || target_business?(business)

        rows = Array(shops || load_target_shops(query: query, limit: limit))
        targets = rows.first(limit).map { |shop| target_from_shop(shop) }
        return if targets.empty?

        new(
          business_name: business.name,
          query: query,
          targets: targets,
          completed_shop_ids: [],
          started_at:
        )
      rescue StandardError => e
        Rails.logger.warn(
          "[ShopQualityVerificationPlan] target selection failed business_id=#{business.id} " \
          "error=#{e.class}: #{e.message}"
        )
        nil
      end

      def for_candidate(candidate)
        metadata = candidate.metadata.to_h.deep_stringify_keys
        payload = metadata["quality_verification_plan"].presence ||
          metadata.dig("decision", "selected", "required_resources", "quality_verification_plan").presence
        return if payload.blank?

        payload = payload.to_h.deep_stringify_keys
        targets = Array(payload["target_shops"]).filter_map { |attributes| target_from_hash(attributes) }
        return if targets.empty?

        new(
          business_name: candidate.business&.name.presence || "対象Business",
          query: payload["query"],
          targets: targets,
          completed_shop_ids: payload["completed_shop_ids"],
          started_at: payload["started_at"].presence || candidate.created_at,
          completed_at: payload["completed_at"]
        )
      end

      private

      def target_business?(business)
        Aicoo::CandidateGenerators::SuelogGenerator.target?(business) && SuelogRecord.configured?
      end

      def load_target_shops(query:, limit:)
        SuelogRecord.ensure_connection!
        scope = ::Suelog::Shop.approved.verification_needed
        scope = filter_for_query(scope, query)
        scope
          .select(:id, :name, :area, :genre, :phone, :smoking_area, :smoking_type, :smoking_unverified, :last_confirmed_on, :on_hold, :hold_reason, :updated_at)
          .order(Arel.sql("last_confirmed_on ASC NULLS FIRST, updated_at ASC, id ASC"))
          .limit(limit)
          .to_a
      end

      def filter_for_query(scope, query)
        text = query.to_s
        area = Aicoo::Suelog::SiteInsightsAdapter::AREA_KEYWORDS.find do |name, keywords|
          text.include?(name) || keywords.any? { |keyword| text.include?(keyword) }
        end
        genre = Aicoo::Suelog::SiteInsightsAdapter::GENRE_DB_GROUPS.find do |name, keywords|
          text.include?(name) || keywords.any? { |keyword| text.include?(keyword) }
        end
        scope = scope.where(area: area.last) if area
        scope = scope.where(genre: genre.last) if genre
        scope
      end

      def target_from_shop(shop)
        id = shop.id.to_s
        Target.new(
          id: id,
          name: shop.name.to_s.presence || "店舗 ##{id}",
          area: shop.area.to_s.presence,
          genre: shop.genre.to_s.presence,
          reason: verification_reason(shop),
          public_url: "#{PUBLIC_BASE_URL}/shops/#{id}",
          admin_url: "#{PUBLIC_BASE_URL}/panel_8m4k/shops/#{id}/edit"
        )
      end

      def target_from_hash(attributes)
        values = attributes.to_h.deep_stringify_keys
        id = values["id"].to_s
        return if id.blank?

        Target.new(
          id: id,
          name: values["name"].to_s.presence || "店舗 ##{id}",
          area: values["area"].presence,
          genre: values["genre"].presence,
          reason: values["reason"].presence,
          public_url: values["public_url"].presence || "#{PUBLIC_BASE_URL}/shops/#{id}",
          admin_url: values["admin_url"].presence || "#{PUBLIC_BASE_URL}/panel_8m4k/shops/#{id}/edit"
        )
      end

      def verification_reason(shop)
        reasons = []
        reasons << "喫煙情報が未確認" if shop.respond_to?(:smoking_unverified) && shop.smoking_unverified
        reasons << "喫煙区分が不明" if unknown_smoking_value?(shop)
        reasons << "最終確認日が未登録" if shop.respond_to?(:last_confirmed_on) && shop.last_confirmed_on.blank?
        if shop.respond_to?(:last_confirmed_on) && shop.last_confirmed_on.present? && shop.last_confirmed_on < 180.days.ago.to_date
          reasons << "最終確認から180日以上経過"
        end
        reasons << "保留理由: #{shop.hold_reason}" if shop.respond_to?(:hold_reason) && shop.hold_reason.present?
        reasons.presence&.join(" / ") || "店舗情報の再確認が必要"
      end

      def unknown_smoking_value?(shop)
        (shop.respond_to?(:smoking_area) && shop.smoking_area == ::Suelog::Shop::UNKNOWN_SMOKING_AREA) ||
          (shop.respond_to?(:smoking_type) && shop.smoking_type == ::Suelog::Shop::UNKNOWN_SMOKING_TYPE)
      end
    end

    def initialize(business_name:, query:, targets:, completed_shop_ids:, started_at:, completed_at: nil)
      @business_name = business_name
      @query = query.to_s.presence
      @targets = Array(targets)
      @completed_shop_ids = Array(completed_shop_ids).map(&:to_s).uniq & target_shop_ids
      @started_at = parse_time(started_at) || Time.current
      @completed_at = completed_at
    end

    def target_shop_ids
      @target_shop_ids ||= targets.map { |target| target.id.to_s }.uniq
    end

    def target_count
      target_shop_ids.size
    end

    def completed_count
      completed_shop_ids.size
    end

    def remaining_count
      [ target_count - completed_count, 0 ].max
    end

    def completed?
      target_count.positive? && remaining_count.zero?
    end

    def title
      prefix = query.present? ? "検索需要「#{query}」に備え、" : ""
      "#{prefix}吸えログの未確認店舗#{target_count}件を確認する（#{completed_count}/#{target_count}件）"
    end

    def target_label
      "吸えログの未確認店舗#{target_count}件（進捗 #{completed_count}/#{target_count}件）"
    end

    def owner_next_step
      return "対象店舗#{target_count}件の確認が完了しました" if completed?

      next_target = targets.find { |target| !completed_shop_ids.include?(target.id.to_s) }
      "#{next_target&.name || '次の対象店舗'}を開き、喫煙情報を確認する（残り#{remaining_count}件）"
    end

    def reason
      "喫煙情報が未確認・不明、または最終確認から180日以上経過している店舗を対象にしています。"
    end

    def expected_effect
      "確認済み店舗情報を#{target_count}件増やし、比較検討時に正確な店舗情報を表示できる状態にする"
    end

    def execution_steps
      [
        "下の対象店舗一覧から未完了の店舗を開く",
        "喫煙可否、紙・加熱式、席喫煙・喫煙所、最終確認日を確認する",
        "吸えログ管理画面で確認結果を保存する",
        "保存後にAICOOの進捗が1件増えたことを確認する"
      ]
    end

    def execution_units
      targets.map do |target|
        {
          "label" => "#{target.name}の喫煙情報を確認する",
          "target_type" => "shop",
          "target_identifier" => "Shop ##{target.id}",
          "target_record_id" => target.id.to_s,
          "target_amount" => 1,
          "estimated_minutes" => 3,
          "reason" => target.reason,
          "public_url" => target.public_url,
          "admin_url" => target.admin_url,
          "completed" => completed_shop_ids.include?(target.id.to_s)
        }.compact
      end
    end

    def evidence
      {
        "source" => %w[suelog_db activity_log],
        "issue_type" => "verification_gap",
        "query" => query,
        "target_identifier" => target_label,
        "current_value" => completed_count,
        "benchmark_value" => target_count,
        "target_amount" => target_count,
        "completed_amount" => completed_count,
        "remaining_amount" => remaining_count,
        "target_unit" => "件",
        "reason" => reason,
        "expected_effect" => expected_effect
      }.compact
    end

    def metadata
      {
        "metric_rule" => METRIC_RULE,
        "query" => query,
        "target_count" => target_count,
        "completed_count" => completed_count,
        "remaining_count" => remaining_count,
        "target_shop_ids" => target_shop_ids,
        "completed_shop_ids" => completed_shop_ids,
        "target_shops" => targets.map(&:to_h),
        "verification_fields" => VERIFICATION_FIELDS,
        "started_at" => started_at.iso8601,
        "last_synced_at" => Time.current.iso8601,
        "completed_at" => completed_at
      }.compact
    end

    def with_completed_shop_ids(ids, completed_at: nil)
      self.class.new(
        business_name: business_name,
        query: query,
        targets: targets,
        completed_shop_ids: ids,
        started_at: started_at,
        completed_at: completed_at
      )
    end

    private

    def parse_time(value)
      return value.in_time_zone if value.respond_to?(:in_time_zone)
      return if value.blank?

      Time.zone.parse(value.to_s)
    rescue ArgumentError, TypeError
      nil
    end
  end
end
