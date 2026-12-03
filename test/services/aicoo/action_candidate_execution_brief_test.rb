require "test_helper"

module Aicoo
  class ActionCandidateExecutionBriefTest < ActiveSupport::TestCase
    test "builds executable before after brief from action candidate metadata" do
      candidate = ActionCandidate.create!(
        business: businesses(:suelog),
        title: "吸えログのCV導線を改善する",
        description: "クリックはあるが送客導線が弱い。",
        action_type: "ui_improvement",
        status: "pending",
        generation_source: "serp",
        immediate_value_yen: 42_000,
        expected_hours: 0.5,
        success_probability: 0.5,
        metadata: {
          "source_query" => "大阪 喫煙 カフェ",
          "target_url" => "/osaka/smoking-cafe",
          "admin_url" => "/admin/articles/12",
          "edit_url" => "/admin/articles/12/edit",
          "resource_type" => "Article",
          "resource_name" => "大阪喫煙カフェ記事",
          "current_title" => "大阪の喫煙カフェ",
          "proposed_title" => "【2026年版】大阪で喫煙できるカフェ比較｜吸えログ",
          "current_meta_description" => "大阪の喫煙カフェを紹介します。",
          "proposed_meta_description" => "大阪で喫煙できるカフェを料金・口コミ・エリア別に比較できます。",
          "current_cta" => "詳細を見る",
          "proposed_cta" => "近くの喫煙カフェを今すぐ確認する",
          "serp_common_words" => [ "比較", "口コミ" ],
          "serp_common_structure" => [ "比較表", "FAQ" ],
          "missing_elements" => [ "料金", "掲載件数" ],
          "serp_top_results" => [
            { "position" => 1, "title" => "大阪 喫煙カフェ 比較", "url" => "https://example.com", "snippet" => "比較できます" }
          ],
          "target_files" => [ "app/views/articles/show.html.erb" ],
          "completion_criteria" => [ "タイトル変更済み", "CTA変更済み" ]
        }
      )

      brief = ActionCandidateExecutionBrief.new(candidate)

      assert_equal "Article", brief.target[:resource_type]
      assert_equal "/admin/articles/12/edit", brief.target[:edit_url]
      assert_equal "【2026年版】大阪で喫煙できるカフェ比較｜吸えログ", brief.before_after_items.first[:after]
      assert_empty brief.serp_comparison[:common_words]
      assert_empty brief.serp_comparison[:missing_elements]
      assert_equal [ "app/views/articles/show.html.erb" ], brief.file_changes
      assert_equal [ "タイトル変更済み", "CTA変更済み" ], brief.completion_criteria
      assert_includes brief.prompt_markdown, "① 検索クエリ"
      assert_includes brief.prompt_markdown, "期待効果"
      assert_no_match(/現在 → 変更後|Codexへ渡す修正文|After（AI生成）/, brief.prompt_markdown)
      assert_includes brief.prompt_markdown, "大阪 喫煙 カフェ"
      assert_equal "吸えログ", brief.openai_context.dig(:business, "name")
      assert_equal "未算出", brief.expected_effects[:ctr]
      assert_equal "未算出", brief.expected_effects[:rank]
    end

    test "hides metric-derived pseudo target url and shows candidate pages" do
      candidate = ActionCandidate.create!(
        business: businesses(:suelog),
        title: "吸えログのCV導線を改善する",
        description: "clicksはある一方でphone/map/affiliate_clicksが少ないため、送客に近い導線を改善します。",
        action_type: "ui_improvement",
        status: "pending",
        generation_source: "ai_business",
        immediate_value_yen: 42_000,
        expected_hours: 0.5,
        success_probability: 0.5,
        metadata: {
          "target_url" => "/map/affiliate_clicks",
          "candidate_pages" => [ "店舗詳細ページ", "地図ページ", "記事内店舗カード" ],
          "source_metric" => "affiliate_clicks"
        }
      )

      brief = ActionCandidateExecutionBrief.new(candidate)

      assert_equal "未特定", brief.target[:url]
      assert_equal [ "店舗詳細ページ", "地図ページ", "記事内店舗カード" ], brief.target[:candidate_pages]
      assert_empty brief.open_links.select { |link| link[:url] == "/map/affiliate_clicks" }
      assert_no_match(/URL: \/map\/affiliate_clicks/, brief.prompt_markdown)
    end

    test "does not use external urls as existing business execution target" do
      business = businesses(:suelog)
      business.update!(project_key: "suelog", repository_name: "suelog")
      candidate = ActionCandidate.create!(
        business:,
        title: "吸えログの流入ページを改善する",
        description: "GSCのページ列に外部URLが混入していても対象にはしない。",
        action_type: "seo_improvement",
        status: "pending",
        generation_source: "business_analyzer",
        immediate_value_yen: 12_000,
        expected_hours: 1,
        success_probability: 0.4,
        metadata: {
          "target_url" => "https://it-trend.jp/log_management/article/84-0008",
          "source_query" => "吸えログ 比較",
          "competitor_urls" => [ "https://it-trend.jp/log_management/article/84-0008" ],
          "competitor_features" => [ "比較表", "FAQ" ],
          "missing_features" => [ "検索条件リンク" ],
          "improvement_reason" => "競合の比較表とFAQを吸えログへ取り入れる"
        }
      )

      brief = ActionCandidateExecutionBrief.new(candidate)

      assert_equal "https://suelog.jp/", brief.target[:url]
      assert_includes candidate.reload.metadata["competitor_urls"], "https://it-trend.jp/log_management/article/84-0008"
      assert_empty brief.open_links.select { |link| link[:url].to_s.include?("it-trend.jp") }
      assert_no_match(/- URL: https:\/\/it-trend\.jp/, brief.prompt_markdown)
      assert_includes brief.prompt_markdown, "参考競合"
      assert_includes brief.prompt_markdown, "https://it-trend.jp/log_management/article/84-0008"
      assert_includes brief.prompt_markdown, "競合の比較表とFAQを吸えログへ取り入れる"
    end

    test "does not use serp results for existing business improvement when policy disallows external sources" do
      candidate = ActionCandidate.create!(
        business: businesses(:suelog),
        title: "吸えログの指名検索対策ページを作る",
        description: "吸えログ 比較のSERPに無関係なログ管理記事が混ざっています。",
        action_type: "seo_article",
        status: "pending",
        generation_source: "serp",
        immediate_value_yen: 18_000,
        expected_hours: 2,
        success_probability: 0.36,
        metadata: {
          "execution_mode" => "content_creation",
          "source_query" => "吸えログ 比較",
          "serp_top_results" => [
            { "position" => 1, "title" => "ログ管理システム比較", "url" => "https://example.com/log", "snippet" => "操作ログと監査ログの比較" },
            { "position" => 2, "title" => "勤怠ログ管理ツール比較", "url" => "https://example.com/time-log", "snippet" => "業務日報とログ管理" },
            { "position" => 3, "title" => "大阪 喫煙可能 カフェ", "url" => "https://example.com/smoking-cafe", "snippet" => "梅田で喫煙可のカフェを探す" }
          ]
        }
      )

      brief = ActionCandidateExecutionBrief.new(candidate)

      assert_empty brief.top_serp_results
      assert_equal "未取得", brief.serp_comparison.dig(:relevance, :status)
      assert_equal "/articles/#{brief.new_article_spec[:slug]}", brief.target[:url]
      assert_equal "/admin/articles/new?slug=#{brief.new_article_spec[:slug]}", brief.target[:admin_url]
      assert_equal "新規作成", brief.article_id
      assert_equal "新規記事", brief.page_change_type
      assert_no_match(/ログ管理システム比較|it-trend/, brief.prompt_markdown)
      assert_empty brief.before_after_items
      assert_empty brief.file_changes
      assert_empty brief.completion_criteria
      assert_equal "comparison", brief.article_plan[:article_type]
      assert_equal "検索キーワードに合う選択肢を比較したい人", brief.article_plan[:target_user]
      assert_equal "比較したい", brief.article_plan[:search_intent]
      assert_includes brief.article_plan[:recommended_sections], "比較表"
      assert_includes brief.article_plan[:internal_links], "記事詳細ページ"
      assert_includes brief.prompt_markdown, "記事タイプ"
      assert_includes brief.prompt_markdown, "記事タイトル"
      assert_includes brief.prompt_markdown, "推奨構成"
      assert_no_match(/本文案|FAQ本文|比較表本文|Codexへ渡す修正文|現在 → 変更後/, brief.prompt_markdown)
      assert_no_match(/- 1位 ログ管理システム比較/, brief.prompt_markdown)
    end
  end
end
