module Aicoo
  module BusinessAnalyzers
    class GenericOpportunityAnalyzer < BaseAnalyzer
      MIN_DEMAND_IMPRESSIONS = 100
      LOW_CTR_THRESHOLD = 0.02.to_d
      LOW_CONVERSION_THRESHOLD = 1

      private

      def handled_business_type?
        true
      end

      def issues
        universal_issues.presence || [
          data_quality_gap_issue,
          demand_without_asset_issue,
          high_impression_low_ctr_issue,
          rank_11_20_gap_issue,
          traffic_without_conversion_issue,
          asset_without_traffic_issue,
          activity_gap_issue
        ].compact
      end

      def universal_issues
        @universal_issues ||= begin
          Aicoo::UniversalAnalysisEngine::OpportunityPatternDetector.call(business:, signals: universal_signals, today:)
        end
      end

      def universal_signals
        @universal_signals ||= Aicoo::UniversalAnalysisEngine::UniversalSignalExtractor.call(business:, today:)
      end

      def data_quality_gap_issue
        return if recent_metrics.any? && conversion_measurement_present?

        missing = []
        missing << "GA4/GSC日次指標" if recent_metrics.empty?
        missing << "CVイベント計測" unless conversion_measurement_present?
        target = missing.first || "計測設定"

        issue(
          key: "data_quality_gap",
          title: "#{target}を確認して成果判断できる状態にする",
          description: "#{business.name}で改善判断に必要なデータが不足しています。",
          action_type: "data_preparation",
          quantity: missing.size.clamp(1, 3),
          unit: "項目",
          why: "#{missing.join(' / ')} が不足しており、次の改善判断の精度が落ちています。",
          expected_effect: "改善候補の信頼度 +20pt",
          expected_value_yen: estimated_value(8_000),
          success_probability: 0.72,
          strategic_value_score: 42,
          risk_reduction_score: 60,
          expected_hours: 0.5,
          metadata: common_metadata(
            "data_quality_gap",
            target_type: "measurement",
            target_identifier: target,
            current_value: recent_metrics.size,
            benchmark_value: 7,
            source_metric: "measurement_readiness",
            required_resources: { "missing" => missing },
            concrete_task: "#{target}を確認する"
          )
        )
      end

      def demand_without_asset_issue
        query = demand_query
        return if query.blank?
        return if asset_exists_for?(query)

        task = task_for_missing_asset(query)
        issue(
          key: "demand_without_asset",
          title: task.fetch(:title),
          description: "#{query} の需要がありますが、対応する#{task.fetch(:asset_label)}が見つかりません。",
          action_type: task.fetch(:action_type),
          quantity: 1,
          unit: task.fetch(:unit),
          why: "GSCまたは内部データに需要シグナルがありますが、Businessの対応資産が不足しています。",
          expected_effect: "新規入口 1件、初月クリック +20",
          expected_value_yen: estimated_value(24_000),
          success_probability: 0.38,
          strategic_value_score: 68,
          risk_reduction_score: 24,
          expected_hours: task.fetch(:hours),
          metadata: common_metadata(
            "demand_without_asset",
            target_type: task.fetch(:target_type),
            target_identifier: query,
            query:,
            current_value: 0,
            benchmark_value: 1,
            source_metric: "gsc_or_internal_demand",
            concrete_task: task.fetch(:title),
            required_resources: task
          )
        )
      end

      def high_impression_low_ctr_issue
        return if recent_impressions < MIN_DEMAND_IMPRESSIONS
        return unless recent_ctr < LOW_CTR_THRESHOLD

        query = demand_query.presence || "流入上位検索入口"
        page_match = page_match_for(query)
        task = search_task_for(query:, page_match:, amount: [ (recent_impressions / 500.0).ceil, 3 ].max.clamp(1, 8))
        amount = [ (recent_impressions / 500.0).ceil, 3 ].max.clamp(1, 8)
        issue(
          key: "high_impression_low_ctr",
          title: task[:title],
          description: task[:description],
          action_type: task[:action_type],
          quantity: amount,
          unit: "件",
          why: "直近7日のimpressions=#{recent_impressions}, clicks=#{recent_clicks}, CTR=#{percent(recent_ctr)}です。",
          expected_effect: "CTR +0.8pt、月間クリック +#{[ amount * 12, 20 ].max}",
          expected_value_yen: estimated_value(22_000),
          success_probability: 0.42,
          strategic_value_score: 58,
          risk_reduction_score: 28,
          expected_hours: 1.2,
          metadata: common_metadata(
            "high_impression_low_ctr",
            target_type: "traffic_entry",
            target_identifier: query,
            query:,
            current_value: recent_ctr.to_f,
            benchmark_value: 0.03,
            source_metric: "ctr",
            concrete_task: task[:concrete_task],
            required_resources: page_match
          )
        )
      end

      def rank_11_20_gap_issue
        position = recent_average_position
        return unless position >= 11 && position <= 20

        query = demand_query.presence || "順位11〜20位の検索入口"
        page_match = page_match_for(query)
        task = search_task_for(query:, page_match:, amount: 1)
        issue(
          key: "rank_11_20_gap",
          title: task[:title],
          description: task[:description],
          action_type: task[:action_type],
          quantity: 1,
          unit: "ページ",
          why: "平均順位が#{position.round(1)}位で、内部リンク・FAQ・比較要素の補強余地があります。",
          expected_effect: "平均順位 +2.0位、CTR +0.6pt",
          expected_value_yen: estimated_value(20_000),
          success_probability: 0.36,
          strategic_value_score: 60,
          risk_reduction_score: 32,
          expected_hours: 1.5,
          metadata: common_metadata(
            "rank_11_20_gap",
            target_type: "page_or_query",
            target_identifier: query,
            query:,
            current_value: position.to_f,
            benchmark_value: 10,
            source_metric: "average_position",
            concrete_task: task[:concrete_task],
            required_resources: page_match
          )
        )
      end

      def traffic_without_conversion_issue
        return unless recent_traffic.positive?
        return unless recent_conversions_total < LOW_CONVERSION_THRESHOLD

        amount = [ top_page_count, 5 ].max.clamp(3, 10)
        event_label = capability.conversion_events.first || "CV"
        issue(
          key: "traffic_without_conversion",
          title: "流入上位#{amount}ページに#{event_label}導線を追加する",
          description: "流入はありますが、CVに近いイベントが少ない状態です。",
          action_type: "ui_improvement",
          quantity: amount,
          unit: "ページ",
          why: "直近7日のtraffic=#{recent_traffic}に対してconversion_events=#{recent_conversions_total}です。",
          expected_effect: "CVイベント +#{amount * 2}/週",
          expected_value_yen: estimated_value(30_000),
          success_probability: 0.4,
          strategic_value_score: 62,
          risk_reduction_score: 34,
          expected_hours: 2,
          metadata: common_metadata(
            "traffic_without_conversion",
            target_type: "conversion_path",
            target_identifier: "流入上位ページ",
            current_value: recent_conversions_total,
            benchmark_value: 1,
            source_metric: "traffic_to_conversion",
            concrete_task: "流入上位#{amount}ページに#{event_label}導線を追加する",
            required_resources: { "conversion_events" => capability.conversion_events }
          )
        )
      end

      def asset_without_traffic_issue
        return unless recent_asset_activity_count.positive?
        return if recent_traffic.positive?

        target = recent_asset_label
        issue(
          key: "asset_without_traffic",
          title: "#{target}への流入導線を3件追加する",
          description: "資産は作成されていますが、流入がまだありません。",
          action_type: "seo_improvement",
          quantity: 3,
          unit: "件",
          why: "直近30日に#{target}のActivityがありますが、直近7日のtrafficが0です。",
          expected_effect: "初回流入 +15クリック/月",
          expected_value_yen: estimated_value(12_000),
          success_probability: 0.34,
          strategic_value_score: 44,
          risk_reduction_score: 22,
          expected_hours: 1,
          metadata: common_metadata(
            "asset_without_traffic",
            target_type: "asset",
            target_identifier: target,
            current_value: recent_traffic,
            benchmark_value: 1,
            source_metric: "asset_traffic",
            concrete_task: "#{target}へ内部リンク・検索入口・導線を3件追加する"
          )
        )
      end

      def activity_gap_issue
        return if recent_activity_count.positive?

        asset = capability.primary_assets.first || "改善対象"
        issue(
          key: "activity_gap",
          title: "#{asset}の改善作業を1件実行する",
          description: "一定期間、改善Activityがありません。",
          action_type: "operations",
          quantity: 1,
          unit: "件",
          why: "直近30日のBusinessActivityLogが0件です。改善サイクルが止まっています。",
          expected_effect: "学習データ 1件追加、次回判断精度向上",
          expected_value_yen: estimated_value(6_000),
          success_probability: 0.55,
          strategic_value_score: 36,
          risk_reduction_score: 40,
          expected_hours: 0.7,
          metadata: common_metadata(
            "activity_gap",
            target_type: "operation",
            target_identifier: asset,
            current_value: recent_activity_count,
            benchmark_value: 1,
            source_metric: "activity_count",
            concrete_task: "#{asset}の小さな改善を1件実行する"
          )
        )
      end

      def pv_maximization_issue
        return unless analysis_data_available?

        target = demand_query.presence || top_asset_label
        issue(
          key: "pv_maximization",
          title: "#{target}のPV最大化TODOを1件作成する",
          description: "PVを増やす余地がある入口または資産を、まず1件の実行TODOにします。",
          action_type: "seo_improvement",
          quantity: 1,
          unit: "件",
          why: "GSC/GA4/DBに分析可能なデータがあるため、PV最大化の候補を0件にせず実行候補として残します。",
          expected_effect: "PV改善TODO 1件、次回判断材料を追加",
          expected_value_yen: estimated_value(10_000),
          success_probability: 0.38,
          strategic_value_score: 46,
          risk_reduction_score: 18,
          expected_hours: 0.8,
          metadata: common_metadata(
            "asset_without_traffic",
            target_type: "pv_growth",
            target_identifier: target,
            current_value: recent_traffic,
            benchmark_value: [ recent_traffic + 1, 1 ].max,
            source_metric: "pv_growth_signal",
            concrete_task: "#{target}のPVを増やす導線改善を1件実行する",
            required_resources: { "fallback_category" => "pv_maximization" }
          ).merge("todo_category" => "pv_maximization")
        )
      end

      def revenue_maximization_issue
        return unless analysis_data_available?

        event_label = capability.conversion_events.first || "CV"
        amount = [ top_page_count, 5 ].max.clamp(3, 10)
        issue(
          key: "revenue_maximization",
          title: "流入上位#{amount}ページの収益最大化TODOを1件作成する",
          description: "収益に近い導線を増やす余地を実行候補として残します。",
          action_type: "ui_improvement",
          quantity: amount,
          unit: "ページ",
          why: "GA4/DBに流入またはCV判断データがあるため、収益最大化候補を0件にしません。",
          expected_effect: "#{event_label}改善TODO 1件、CVイベント +#{[ amount, 1 ].max}/週",
          expected_value_yen: estimated_value(18_000),
          success_probability: 0.36,
          strategic_value_score: 54,
          risk_reduction_score: 26,
          expected_hours: 1.2,
          metadata: common_metadata(
            "traffic_without_conversion",
            target_type: "conversion_path",
            target_identifier: "流入上位ページ",
            current_value: recent_conversions_total,
            benchmark_value: 1,
            source_metric: "revenue_growth_signal",
            concrete_task: "流入上位#{amount}ページに#{event_label}導線を追加する",
            required_resources: {
              "fallback_category" => "revenue_maximization",
              "conversion_events" => capability.conversion_events
            }
          ).merge("todo_category" => "revenue_maximization")
        )
      end

      def db_strengthening_issue
        return unless analysis_data_available?

        asset = data_asset_label
        issue(
          key: "db_strengthening",
          title: "#{asset}のDB強化TODOを1件作成する",
          description: "Business DBを強くする作業候補を実行候補として残します。",
          action_type: "data_preparation",
          quantity: 1,
          unit: "件",
          why: "DBまたはActivityに判断材料があるため、DB強化候補を0件にしません。",
          expected_effect: "DB改善TODO 1件、分析精度とCV判断材料を追加",
          expected_value_yen: estimated_value(9_000),
          success_probability: 0.5,
          strategic_value_score: 44,
          risk_reduction_score: 38,
          expected_hours: 0.8,
          metadata: common_metadata(
            "activity_gap",
            target_type: "business_db",
            target_identifier: asset,
            current_value: recent_activity_count,
            benchmark_value: 1,
            source_metric: "business_db_strength",
            concrete_task: "#{asset}のデータ品質を1件改善する",
            required_resources: { "fallback_category" => "db_strengthening" }
          ).merge("todo_category" => "db_strengthening")
        )
      end

      def ctr_improvement_todo_issue
        return unless analysis_data_available?

        query = demand_query.presence || "表示回数のある検索入口"
        issue(
          key: "ctr_improvement",
          title: "#{query}のCTR改善TODOを1件作成する",
          description: "CTR改善の余地を実行候補として残します。",
          action_type: "seo_improvement",
          quantity: 1,
          unit: "件",
          why: "GSC/GA4に検索または流入データがあるため、CTR改善候補を0件にしません。",
          expected_effect: "CTR改善TODO 1件、クリック改善余地を確認",
          expected_value_yen: estimated_value(12_000),
          success_probability: 0.34,
          strategic_value_score: 48,
          risk_reduction_score: 20,
          expected_hours: 0.8,
          metadata: common_metadata(
            "high_impression_low_ctr",
            target_type: "traffic_entry",
            target_identifier: query,
            query:,
            current_value: recent_ctr.to_f,
            benchmark_value: 0.03,
            source_metric: "ctr_improvement_signal",
            concrete_task: "#{query}のタイトル・meta改善候補を1件具体化する",
            required_resources: { "fallback_category" => "ctr_improvement" }
          ).merge("todo_category" => "ctr_improvement")
        )
      end

      def auto_todo_issue
        return unless analysis_data_available?

        asset = capability.primary_assets.first || top_asset_label
        issue(
          key: "auto_todo",
          title: "#{asset}の自動TODOを1件作成する",
          description: "分析データから今日処理できるTODOを最低1件残します。",
          action_type: "operations",
          quantity: 1,
          unit: "件",
          why: "GSC/GA4/DBのいずれかにデータがあるため、候補0件で止めず自動TODOを生成します。",
          expected_effect: "自動TODO 1件、改善サイクルを継続",
          expected_value_yen: estimated_value(7_000),
          success_probability: 0.55,
          strategic_value_score: 40,
          risk_reduction_score: 36,
          expected_hours: 0.5,
          metadata: common_metadata(
            "activity_gap",
            target_type: "operation",
            target_identifier: asset,
            current_value: recent_activity_count,
            benchmark_value: 1,
            source_metric: "auto_todo_signal",
            concrete_task: "#{asset}の改善TODOを1件実行する",
            required_resources: { "fallback_category" => "auto_todo" }
          ).merge("todo_category" => "auto_todo")
        )
      end

      def common_metadata(pattern, target_type:, target_identifier:, current_value:, benchmark_value:, source_metric:, concrete_task:, query: nil, required_resources: {})
        page_match = page_match_for(query.presence || target_identifier)
        {
          "opportunity_type" => pattern,
          "target_type" => target_type,
          "target_identifier" => target_identifier,
          "target_url_or_identifier" => target_identifier,
          "source_query" => query,
          "current_value" => current_value,
          "benchmark_value" => benchmark_value,
          "source_metric" => source_metric,
          "concrete_task" => concrete_task,
          "evidence_sources" => evidence_sources_for(pattern),
          "business_capabilities" => capability.to_h,
          "required_resources" => required_resources,
          "page_exists" => page_match[:page_exists],
          "matched_page" => page_match[:matched_page],
          "recommended_slug" => page_match[:recommended_slug],
          "creation_type" => page_match[:creation_type],
          "work_type" => page_match[:work_type],
          "codex_eligible" => codex_eligible_for(pattern),
          "candidate_pages" => candidate_pages_for(target_identifier)
        }.compact
      end

      def capability
        @capability ||= Aicoo::BusinessCapabilityProfile.for(business)
      end

      def recent_metrics
        @recent_metrics ||= business.business_metric_dailies.where(recorded_on: (today - 6)..today).to_a
      end

      def recent30_metrics
        @recent30_metrics ||= business.business_metric_dailies.where(recorded_on: (today - 29)..today).to_a
      end

      def recent_total(metric)
        recent_metrics.sum { |record| record.public_send(metric).to_i }
      end

      def recent_average(metric)
        values = recent_metrics.filter_map { |record| record.public_send(metric).to_d if record.public_send(metric).to_d.positive? }
        return 0.to_d if values.empty?

        values.sum / values.size
      end

      def recent_impressions = recent_total(:impressions)
      def recent_clicks = recent_total(:clicks)
      def recent_sessions = recent_total(:sessions)
      def recent_pageviews = recent_total(:pageviews)
      def recent_conversions = recent_total(:conversions)

      def recent_conversion_clicks
        recent_total(:phone_clicks) + recent_total(:map_clicks) + recent_total(:affiliate_clicks)
      end

      def recent_conversions_total
        recent_conversions + recent_conversion_clicks
      end

      def recent_traffic
        recent_clicks + recent_sessions + recent_pageviews
      end

      def recent_ctr
        return 0.to_d if recent_impressions.zero?

        recent_clicks.to_d / recent_impressions.to_d
      end

      def recent_average_position
        recent_average(:average_position)
      end

      def recent_activity_count
        @recent_activity_count ||= business.business_activity_logs.where(occurred_at: 30.days.ago..Time.current).count
      end

      def recent_asset_activity_count
        @recent_asset_activity_count ||= business.business_activity_logs
                                                 .where(resource_type: asset_resource_types, occurred_at: 30.days.ago..Time.current)
                                                 .count
      end

      def recent_asset_label
        capability.content_assets.first || capability.primary_assets.first || "作成済み資産"
      end

      def top_asset_label
        capability.primary_assets.first || capability.content_assets.first || "主要資産"
      end

      def data_asset_label
        if capability.has_listings
          "掲載データ"
        elsif capability.has_articles
          "記事データ"
        elsif capability.has_lp
          "LPデータ"
        else
          "Business DB"
        end
      end

      def asset_resource_types
        types = []
        types << "Article" if capability.has_articles
        types << "LandingPage" if capability.has_lp
        types << "Shop" if capability.has_listings
        types.presence || %w[Article LandingPage Page]
      end

      def conversion_measurement_present?
        recent_conversions_total.positive? || recent_metrics.any? { |record| record.event_count.to_i.positive? }
      end

      def analysis_data_available?
        recent30_metrics.any? ||
          recent_activity_count.positive?
      end

      def demand_query
        @demand_query ||= universal_signals.find { |signal| signal.source == "query" }&.query
      end

      def asset_exists_for?(query)
        normalized = query.to_s.downcase
        return false if normalized.blank?

        business.business_activity_logs
                .where(resource_type: asset_resource_types, occurred_at: 180.days.ago..Time.current)
                .where("title ILIKE ? OR diff_summary ILIKE ?", "%#{normalized}%", "%#{normalized}%")
                .exists?
      end

      def page_match_for(query)
        normalized = query.to_s.downcase
        return { page_exists: false, matched_page: nil, recommended_slug: nil, creation_type: "data_shortage", work_type: "data_shortage" } if normalized.blank?

        log = business.business_activity_logs
                      .where(resource_type: asset_resource_types, occurred_at: 180.days.ago..Time.current)
                      .where("title ILIKE ? OR diff_summary ILIKE ?", "%#{normalized}%", "%#{normalized}%")
                      .order(occurred_at: :desc, created_at: :desc)
                      .first
        if log
          return {
            page_exists: true,
            matched_page: activity_page_path(log),
            recommended_slug: nil,
            creation_type: "existing_page_improvement",
            work_type: "existing_page_improvement"
          }
        end

        work_type = creation_type_for_missing_page(query)
        {
          page_exists: false,
          matched_page: nil,
          recommended_slug: recommended_slug_for(query),
          creation_type: work_type,
          work_type:
        }
      end

      def activity_page_path(log)
        slug = log.metadata.to_h["slug"].presence || log.after_snapshot.to_h["slug"].presence || log.resource_id
        return "/" if slug.blank?
        return slug.to_s if slug.to_s.start_with?("/")
        return "/articles/#{slug}" if log.resource_type == "Article"

        "/#{slug}"
      end

      def recommended_slug_for(query)
        parameterized = query.to_s.parameterize
        parameterized.presence || "article-#{Digest::SHA1.hexdigest(query.to_s).first(10)}"
      end

      def creation_type_for_missing_page(query)
        return "data_shortage" if query.to_s.squish.blank?
        return "search_intent_analysis" if ambiguous_branded_comparison_query?(query)
        return "new_article" if new_article_candidate_query?(query)
        return "new_article" if capability.has_articles
        return "new_lp" if capability.has_lp

        "new_category"
      end

      def new_article_candidate_query?(query)
        text = query.to_s.squish
        normalized = text.downcase
        business_name = business.name.to_s.downcase
        branded_query = business_name.present? && normalized.include?(business_name)
        return true if branded_query && text.match?(/比較|とは|違い|評判|口コミ|おすすめ|使い方|サービス/)

        capability.has_articles
      end

      def search_task_for(query:, page_match:, amount:)
        case page_match[:work_type]
        when "existing_page_improvement"
          {
            title: "#{query}のCTRを#{amount}件改善する",
            description: "表示回数はありますがCTRが低く、検索結果またはファーストビューでクリック理由が弱い状態です。",
            action_type: "seo_improvement",
            concrete_task: "#{query}のタイトル・meta・ファーストビュー訴求を#{amount}件改善する"
          }
        when "search_intent_analysis"
          {
            title: "「#{query}」の検索意図と対応ページ要件を確認する",
            description: "#{query} の検索需要はありますが、改善対象ページと検索意図が確定していません。",
            action_type: "opportunity_validation",
            concrete_task: "「#{query}」の検索意図と対応ページ要件を確認する"
          }
        when "new_lp"
          {
            title: "「#{query}」向けのLPを1ページ作成する",
            description: "#{query} の検索需要がありますが、対応LPが見つかりません。",
            action_type: "build_lp",
            concrete_task: "「#{query}」向けのLPを1ページ作成する"
          }
        when "new_category"
          {
            title: "「#{query}」向けのカテゴリページを1ページ作成する",
            description: "#{query} の検索需要がありますが、対応カテゴリページが見つかりません。",
            action_type: "seo_article",
            concrete_task: "「#{query}」向けのカテゴリページを1ページ作成する"
          }
        else
          {
            title: "「#{query}」向けの新規記事候補を作成する",
            description: "#{query} の検索需要がありますが、対応ページが見つかりません。記事企画として提案します。",
            action_type: "new_article_candidate",
            concrete_task: "「#{query}」向けの新規記事候補を作成する"
          }
        end
      end

      def task_for_missing_asset(query)
        if ambiguous_branded_comparison_query?(query)
          return {
            title: "「#{query}」の検索意図と比較対象を確認する",
            asset_label: "比較対象",
            action_type: "opportunity_validation",
            target_type: "search_query",
            unit: "件",
            hours: 0.5
          }
        end

        if capability.has_articles
          {
            title: "「#{query}」向けの新規記事候補を作成する",
            asset_label: "記事",
            action_type: "new_article_candidate",
            target_type: "article",
            unit: "本",
            hours: 1.5
          }
        elsif capability.has_lp
          {
            title: "#{query}に対応するLPセクションを1つ追加する",
            asset_label: "LPセクション",
            action_type: "lp_improvement",
            target_type: "lp_section",
            unit: "セクション",
            hours: 1.2
          }
        else
          {
            title: "#{query}に対応する受け皿ページを1つ作成する",
            asset_label: "受け皿",
            action_type: "asset_creation",
            target_type: "page",
            unit: "件",
            hours: 1.5
          }
        end
      end

      def ambiguous_branded_comparison_query?(query)
        query.to_s.squish == [ business.name, "比較" ].compact_blank.join(" ").squish
      end

      def top_page_count
        [ (recent_pageviews / 100.0).ceil, 3 ].max
      end

      def evidence_sources_for(pattern)
        {
          "demand_without_asset" => %w[gsc business_db],
          "demand_without_supply" => %w[gsc business_db],
          "high_impression_low_ctr" => %w[gsc ga4],
          "rank_11_20_gap" => %w[gsc],
          "near_win_position" => %w[gsc],
          "traffic_without_conversion" => %w[ga4 business_db],
          "high_traffic_low_conversion" => %w[ga4 business_db],
          "funnel_drop" => %w[ga4 business_db],
          "asset_without_traffic" => %w[ga4 activity_log],
          "asset_missing" => %w[gsc business_db],
          "weak_existing_asset" => %w[gsc ga4 activity_log],
          "supply_gap" => %w[gsc business_db],
          "verification_gap" => %w[business_db activity_log],
          "engagement_signal" => %w[ga4 activity_log],
          "activity_gap" => %w[activity_log],
          "data_quality_gap" => %w[business_db]
        }.fetch(pattern, %w[business_db])
      end

      def codex_eligible_for(pattern)
        pattern.in?(%w[traffic_without_conversion data_quality_gap])
      end

      def candidate_pages_for(target_identifier)
        [ target_identifier ].compact_blank
      end

      def estimated_value(base)
        multiplier = [ recent30_metrics.size / 7.0, 1 ].max
        (base * multiplier).round
      end

      def percent(value)
        "#{(value.to_d * 100).round(1)}%"
      end

      def issue(**attributes)
        Issue.new(**{ confidence_score: confidence_score }.merge(attributes))
      end

      def confidence_score
        case recent30_metrics.size
        when 0 then 18
        when 1..2 then 24
        when 3..6 then 34
        when 7...14 then 42
        when 14...30 then 52
        else 64
        end
      end
    end
  end
end
