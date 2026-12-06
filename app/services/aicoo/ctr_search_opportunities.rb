require "csv"
require "uri"

module Aicoo
  class CtrSearchOpportunities
    Opportunity = Data.define(:url, :query, :impressions, :clicks, :ctr, :position, :benchmark_ctr, :additional_clicks, :sample_warning, :kind, :page_count, :example_queries)
    Result = Data.define(:opportunities, :start_date, :end_date, :imported_at)
    MIN_PEER_IMPRESSIONS = 100
    MIN_PEER_PAIRS = 3
    LOW_SAMPLE_IMPRESSIONS = 30

    def self.call(business:)
      new(business:).call
    end

    def initialize(business:)
      @business = business
    end

    def call
      source = imports.find { |import| (rows = rows_for(import)).any? }
      return Result.new([], nil, nil, nil) unless source

      rows = rows_for(source)
      last_day = rows.map { |row| row[:date] }.max
      first_day = last_day - 27
      rows = rows.select { |row| row[:date].between?(first_day, last_day) }
      rows = rows.reject { |row| shop_subpage?(row[:url]) }
      return Result.new([], nil, nil, source.imported_at) if rows.empty?

      groups = rows.group_by { |row| [ row[:url], row[:query] ] }.map do |(url, query), records|
        impressions = records.sum { |row| row[:impressions] }
        clicks = records.sum { |row| row[:clicks] }
        next unless impressions.positive? && clicks <= impressions

        position = records.sum { |row| row[:position] * row[:impressions] } / impressions
        { url:, query:, impressions:, clicks:, ctr: clicks.to_d / impressions, position: }
      end.compact

      shop_groups, groups = groups.partition { |group| shop_page?(group[:url]) }

      band_totals = groups.group_by { |group| rank_band(group[:position]) }.transform_values do |entries|
        { count: entries.size, impressions: entries.sum { |entry| entry[:impressions] }, clicks: entries.sum { |entry| entry[:clicks] } }
      end
      opportunities = groups.filter_map do |group|
        totals = band_totals.fetch(rank_band(group[:position]))
        peer_impressions = totals[:impressions] - group[:impressions]
        benchmark = if totals[:count] - 1 >= MIN_PEER_PAIRS && peer_impressions >= MIN_PEER_IMPRESSIONS
          (totals[:clicks] - group[:clicks]).to_d / peer_impressions
        end
        next if benchmark && group[:ctr] >= benchmark

        gain = benchmark ? (group[:impressions] * (benchmark - group[:ctr])).round(1) : nil
        Opportunity.new(
          group[:url], group[:query], group[:impressions], group[:clicks], group[:ctr], group[:position],
          benchmark, gain, group[:impressions] < LOW_SAMPLE_IMPRESSIONS, :page, nil, []
        )
      end
      opportunities.sort_by! { |item| [ item.additional_clicks ? 0 : 1, -(item.additional_clicks || 0), -item.impressions, item.url, item.query ] }
      opportunities.unshift(shop_template_opportunity(shop_groups)) if shop_groups.any?
      Result.new(opportunities, rows.map { |row| row[:date] }.min, last_day, source.imported_at)
    end

    private

    attr_reader :business

    def shop_template_opportunity(groups)
      impressions = groups.sum { |group| group[:impressions] }
      clicks = groups.sum { |group| group[:clicks] }
      queries = groups.group_by { |group| group[:query] }
        .sort_by { |query, entries| [ -entries.sum { |entry| entry[:impressions] }, query ] }
        .first(3).map(&:first)
      Opportunity.new(
        nil, nil, impressions, clicks, clicks.to_d / impressions,
        groups.sum { |group| group[:position] * group[:impressions] } / impressions,
        nil, nil, impressions < LOW_SAMPLE_IMPRESSIONS, :shop_template,
        groups.map { |group| URI.parse(group[:url]).path.sub(%r{/\z}, "") }.uniq.size, queries
      )
    end

    def shop_page?(url)
      URI.parse(url).path.match?(%r{\A/shops/\d+/?\z})
    end

    def shop_subpage?(url)
      URI.parse(url).path.match?(%r{\A/shops/\d+/.+})
    end

    def imports
      site_ids = AicooAnalyticsSite.where(business_id: business.id).select(:id)
      business_imports = DataImport.joins(:data_source).where(data_sources: { business_id: business.id, source_type: "gsc" })
      site_imports = DataImport.joins(:data_source).where(data_sources: { source_type: "gsc" }, aicoo_analytics_site_id: site_ids)
      DataImport.where(id: business_imports.select(:id)).or(DataImport.where(id: site_imports.select(:id))).recent.limit(20).to_a
    end

    def rows_for(import)
      @rows_by_import ||= {}
      @rows_by_import[import.id] ||= begin
        text = import.processed_text.presence || import.raw_text
        rows = CSV.parse(text.to_s, headers: true)
        next_rows = rows.filter_map do |row|
          data = row.to_h.stringify_keys
          query = (data["query"] || data["検索クエリ"]).to_s.squish
          url = owned_url(data["page"] || data["ページ"] || data["url"])
          date = Date.iso8601(data["date"].to_s) rescue nil
          impressions = decimal(data["impressions"] || data["表示回数"])
          clicks = decimal(data["clicks"] || data["クリック数"])
          position = decimal(data["position"] || data["average_position"] || data["掲載順位"])
          next if query.blank? || url.blank? || date.nil? || impressions.nil? || clicks.nil? || position.nil?
          next if impressions <= 0 || clicks < 0 || position <= 0

          { query:, url:, date:, impressions:, clicks:, position: }
        end
        next_rows.uniq { |row| [ row[:url], row[:query], row[:date] ] }
      rescue CSV::MalformedCSVError, ArgumentError, TypeError
        []
      end
    end

    def owned_url(value)
      uri = URI.parse(value.to_s)
      return unless %w[http https].include?(uri.scheme) && uri.host.present? && uri.userinfo.blank?

      domain = business.gsc_site_url.to_s.delete_prefix("sc-domain:")
      domain = URI.parse(domain).host if domain.match?(%r{\Ahttps?://}i)
      return if domain.blank? || !(uri.host.downcase == domain.downcase || uri.host.downcase.end_with?(".#{domain.downcase}"))

      uri.fragment = nil
      uri.to_s
    rescue URI::InvalidURIError
      nil
    end

    def decimal(value)
      text = value.to_s.delete(",").strip
      return unless text.match?(/\A\d+(?:\.\d+)?\z/)

      BigDecimal(text)
    rescue ArgumentError
      nil
    end

    def rank_band(position)
      return 0 if position <= 5
      return 1 if position <= 10
      return 2 if position <= 20
      return 3 if position <= 50

      4
    end
  end
end
