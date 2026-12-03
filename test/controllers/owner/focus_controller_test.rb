require "test_helper"

module Owner
  class FocusControllerTest < ActionDispatch::IntegrationTest
    setup do
      ActionCandidate.update_all(status: "done")
      AutoRevisionTask.delete_all
      AicooDailyRunStep.delete_all
      AicooDailyRun.delete_all
      Business.where(created_by_aicoo: true).update_all(resource_status: "archived")
    end

    test "focus does not auto publish new businesses as a side effect" do
      publisher = ->(**) { raise "AutoNewBusinessPublisher must not run from owner/focus" }

      Aicoo::Serp::AutoNewBusinessPublisher.stub(:call, publisher) do
        assert_no_difference([ "Business.count", "AicooLabLandingPage.count", "ActionCandidate.count" ]) do
          get owner_focus_url
        end
      end

      assert_response :success
    end

    test "shows Today as ranking list without hero card" do
      high = create_today_candidate!(
        title: "梅田の未確認店舗を30件確認済みにする",
        immediate_value_yen: 90_000,
        expected_hours: 1.5,
        success_probability: 0.8
      )
      low = create_today_candidate!(
        title: "難波の未確認店舗を10件確認済みにする",
        immediate_value_yen: 10_000,
        expected_hours: 1,
        success_probability: 0.5
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, "Today"
      assert_includes response.body, "収益優先"
      assert_includes response.body, "学習優先"
      assert_includes response.body, "バランス"
      assert_includes response.body, "今日処理するAction"
      assert_includes response.body, "施策期待値"
      assert_includes response.body, "想定時間"
      assert_includes response.body, "期待時給"
      assert_includes response.body, "成功率"
      assert_includes response.body, "実行方法"
      assert_includes response.body, high.title
      assert_includes response.body, low.title
      assert_operator response.body.index(high.title), :<, response.body.index(low.title)
      assert_not_includes response.body, "aicoo-decision-hero"
      assert_not_includes response.body, "Developer Mode"
      assert_not_includes response.body, "運用・実行管理"
      assert_not_includes response.body, "Auto Build"
      assert_not_includes response.body, "Queue"
      assert_not_includes response.body, "Raw Data"
      assert_not_includes response.body, "Prompt一覧"
      assert_not_includes response.body, "今日すぐ実行すべき改善はありません。"
    end

    test "ranking tabs keep user on Today page" do
      get owner_focus_url(mode: "learning")

      assert_response :success
      assert_select "a[href='#{owner_focus_path(mode: "revenue")}']", text: "収益優先"
      assert_select "a[href='#{owner_focus_path(mode: "learning")}']", text: "学習優先"
      assert_select "a[href='#{owner_focus_path(mode: "balanced")}']", text: "バランス"
    end

    test "detail links open action workspace instead of business detail" do
      candidate = create_today_candidate!(title: "流入上位5記事に店舗リンクを25件追加する")

      get owner_focus_url

      assert_response :success
      assert_select "a[href='#{action_workspace_path(candidate)}']", text: "詳細を見る"
      today_section = response.body.split("<details class=\"aicoo-developer-mode\"").first
      assert_not_includes today_section, "href=\"#{business_path(candidate.business)}\""
    end

    test "hides incomplete analyzer result from Today" do
      incomplete = ActionCandidate.create!(
        business: businesses(:suelog),
        title: "検索需要があるテーマの記事を1本追加する",
        status: "approved",
        action_type: "seo_article",
        generation_source: "business_analyzer",
        immediate_value_yen: 50_000,
        expected_hours: 1,
        success_probability: 0.7,
        evaluation_reason: "Analyzer intermediate result",
        metadata: {
          "execution_mode" => "content_creation",
          "action_plan" => {
            "target" => "吸えログ 比較",
            "execution_steps" => [ "記事を書く" ],
            "execution_units" => [
              {
                "label" => "検索需要があるテーマの記事を1本追加する",
                "target_amount" => 1,
                "estimated_minutes" => 90
              }
            ]
          }
        }
      )
      concrete = create_today_candidate!(title: "「吸えログ 比較」向けの比較記事を1本作成する")

      get owner_focus_url

      assert_response :success
      assert_includes response.body, concrete.title
      assert_includes response.body, incomplete.title
      assert_select "a[href='#{action_workspace_path(incomplete)}']", text: "詳細を見る", count: 1
      assert_includes response.body, "作業名要確認"
      assert_nil incomplete.reload.metadata["today_exclusion_reason"]
      assert_includes incomplete.metadata.fetch("today_quality_warnings"), "作業名要確認"
    end

    test "does not show dashboard in sidebar" do
      get owner_focus_url

      assert_response :success
      assert_includes response.body, "CEOモード"
      assert_includes response.body, "今日やること"
      assert_includes response.body, "新規事業探索"
      assert_includes response.body, "事業一覧"
      assert_includes response.body, "運用状況"
      assert_not_includes response.body, ">Dashboard<"
      assert_not_includes response.body, ">操作盤<"
      assert_not_includes response.body, ">Auto Build<"
      assert_not_includes response.body, ">Learning<"
      assert_not_includes response.body, ">Revenue<"
      assert_not_includes response.body, ">Action Candidates<"
    end

    test "deduplicates repeated stuck daily runs while keeping improvements visible" do
      3.times do |index|
        run = AicooDailyRun.create!(
          target_date: Date.new(2026, 7, 10),
          status: "stuck",
          source: "cron",
          started_at: (index + 1).hours.ago,
          error_message: "business_metrics_import timeout"
        )
        run.aicoo_daily_run_steps.create!(
          step_name: "business_metrics_import",
          status: "running",
          started_at: run.started_at,
          error_message: "business_metrics_import timeout"
        )
      end
      improvement = create_today_candidate!(title: "梅田の未確認店舗を30件確認済みにする")

      get owner_focus_url

      assert_response :success
      assert_includes response.body, "Daily Runが business_metrics_import で継続停止"
      assert_includes response.body, "同一障害 3件"
      assert_equal 1, response.body.scan("Daily Runが business_metrics_import で継続停止").size
      assert_includes response.body, improvement.title
    end

    test "daily run issue shows avoided loss valuation instead of zero yen" do
      create_today_candidate!(
        title: "梅田の未確認店舗を30件確認済みにする",
        immediate_value_yen: 90_000,
        expected_profit_yen: 90_000,
        expected_learning_value_yen: 12_000
      )
      run = create_stuck_daily_run!(target_date: Date.new(2026, 7, 10))

      get owner_focus_url

      assert_response :success
      assert_includes response.body, "Daily Runが business_metrics_import で継続停止"
      assert_includes response.body, "損失回避額"
      assert_includes response.body, "修正コスト"
      assert_includes response.body, "算定方法"
      assert_not_includes response.body, ">¥0<"

      valuation = run.aicoo_daily_run_steps.first.reload.metadata.fetch("today_valuation")
      assert_operator valuation.fetch("avoided_loss_yen"), :>, 0
      assert_operator valuation.fetch("final_expected_value_yen"), :>, 0
      assert_equal 10_000, valuation.fetch("repair_cost_yen")
    end

    test "deduplicates stuck daily runs across target dates by root cause" do
      7.times do |index|
        run = AicooDailyRun.create!(
          target_date: Date.new(2026, 7, 10) - index.days,
          status: "stuck",
          source: "cron",
          started_at: (index + 1).hours.ago,
          error_message: "business_metrics_import timeout"
        )
        run.aicoo_daily_run_steps.create!(
          step_name: "business_metrics_import",
          status: "running",
          started_at: run.started_at,
          error_message: "business_metrics_import timeout"
        )
      end

      get owner_focus_url

      assert_response :success
      assert_equal 1, response.body.scan("Daily Runが business_metrics_import で継続停止").size
      assert_includes response.body, "影響日数 7日"
      assert_includes response.body, "同一障害 7件"
    end

    test "does not show recovered daily run incident after recent successful steps" do
      stuck = AicooDailyRun.create!(
        target_date: Date.new(2026, 7, 10),
        status: "stuck",
        source: "cron",
        started_at: 3.hours.ago,
        error_message: "insight_generation timeout"
      )
      stuck.aicoo_daily_run_steps.create!(
        step_name: "insight_generation",
        status: "failed",
        started_at: stuck.started_at,
        finished_at: stuck.started_at + 5.minutes,
        error_message: "insight_generation timeout"
      )
      2.times do |index|
        run = AicooDailyRun.create!(
          target_date: Date.new(2026, 7, 11) + index.days,
          status: "partial_failed",
          source: "cron",
          started_at: (2 - index).hours.ago,
          finished_at: (2 - index).hours.ago + 10.minutes
        )
        run.aicoo_daily_run_steps.create!(
          step_name: "insight_generation",
          status: "success",
          started_at: run.started_at,
          finished_at: run.finished_at
        )
      end

      get owner_focus_url

      assert_response :success
      assert_not_includes response.body, "Daily Runが insight_generation で継続停止"
      assert_not_includes response.body, "insight_generation 継続停止"
    end

    test "daily run avoided loss grows with impact days" do
      board = Aicoo::TodayActionBoard.new
      one_day_runs = [ create_stuck_daily_run!(target_date: Date.new(2026, 7, 10)) ]
      one_day = board.send(:daily_run_issue_valuation, one_day_runs, latest: one_day_runs.last)

      AicooDailyRunStep.delete_all
      AicooDailyRun.delete_all
      three_day_runs = 3.times.map { |index| create_stuck_daily_run!(target_date: Date.new(2026, 7, 10) - index.days) }
      three_days = board.send(:daily_run_issue_valuation, three_day_runs, latest: three_day_runs.last)

      assert_operator three_days.avoided_loss_yen, :>, one_day.avoided_loss_yen
    end

    test "daily run issue ranks by recovery delta instead of negative loss value" do
      board = Aicoo::TodayActionBoard.new
      runs = [ create_stuck_daily_run!(target_date: Date.new(2026, 7, 10)) ]

      valuation = board.send(:daily_run_issue_valuation, runs, latest: runs.last)

      assert_operator valuation.expected_value_if_no_action_yen, :<, 0
      assert_equal valuation.expected_value_if_action_yen - valuation.expected_value_if_no_action_yen - valuation.repair_cost_yen,
                   valuation.action_expected_value_delta_yen
      assert_not_equal valuation.expected_value_if_no_action_yen, valuation.action_expected_value_delta_yen
    end

    test "duplicate stuck runs are grouped without simply multiplying loss by run count" do
      board = Aicoo::TodayActionBoard.new
      single_run = [ create_stuck_daily_run!(target_date: Date.new(2026, 7, 10)) ]
      single = board.send(:daily_run_issue_valuation, single_run, latest: single_run.last)

      AicooDailyRunStep.delete_all
      AicooDailyRun.delete_all
      duplicate_runs = 5.times.map { create_stuck_daily_run!(target_date: Date.new(2026, 7, 10)) }
      grouped = board.send(:daily_run_issue_valuation, duplicate_runs, latest: duplicate_runs.last)

      assert_operator grouped.avoided_loss_yen, :<, single.avoided_loss_yen * 2
    end

    test "excludes action candidates with external target urls" do
      external = create_today_candidate!(
        title: "外部サイトを改善する",
        metadata: {
          "execution_mode" => "manual_operation",
          "concrete_task" => "外部サイトを改善する",
          "target_url" => "https://it-trend.jp/log_management/article/84-0008",
          "action_plan" => {
            "summary" => "外部サイトを改善する",
            "target" => "https://it-trend.jp/log_management/article/84-0008",
            "owner_next_step" => "外部サイトを見る",
            "execution_steps" => [ "外部サイトを見る" ],
            "execution_units" => [ { "label" => "外部サイトを見る" } ]
          }
        }
      )

      get owner_focus_url

      assert_response :success
      assert_not_includes response.body, "https://it-trend.jp/log_management/article/84-0008"
      assert_equal "external_reference_target", external.reload.metadata["today_exclusion_reason"]
    end

    test "shows candidates with missing target and missing owner next step with warnings" do
      candidate = create_today_candidate!(
        title: "対象が未確定の施策",
        metadata: {
          "execution_mode" => "manual_operation",
          "concrete_task" => "対象が未確定の施策",
          "action_plan" => {
            "summary" => "対象が未確定の施策"
          }
        }
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, candidate.title
      assert_includes response.body, "対象未特定"
      assert_includes response.body, "次の行動要具体化"
      assert_nil candidate.reload.metadata["today_exclusion_reason"]
      assert_includes candidate.metadata.fetch("today_quality_warnings"), "対象未特定"
      assert_includes candidate.metadata.fetch("today_quality_warnings"), "次の行動要具体化"
    end

    test "legacy shop growth candidate shows a concrete quantity without changing ranking values" do
      candidate = action_candidates(:nagazakicho_article)
      candidate.update_columns(
        title: "吸えログの店舗データを増やす",
        status: "idea",
        action_type: "data_preparation",
        generation_source: "ai_business",
        immediate_value_yen: 8_000,
        success_probability: 0.4,
        evaluation_reason: "metric_rule:early_shop_data_shortage\n店舗数不足: 直近30日のShop Activityがありません。",
        metadata: { "metric_rule" => Aicoo::ShopDataGrowthPlan::METRIC_RULE },
        updated_at: Time.current
      )
      candidate.reload
      ranking_values = candidate.attributes.slice(
        "expected_profit_yen",
        "final_score",
        "expected_hours",
        "success_probability"
      )
      expected_value_context = Aicoo::BusinessExpectedValue::BatchContext.new(Business.real_businesses)
      expected_value_context.define_singleton_method(:suelog_shop_click_inputs) do |start_at:, end_at:|
        { "source" => "test", "total_clicks" => 0, "start_at" => start_at, "end_at" => end_at }
      end
      context_class = Aicoo::BusinessExpectedValue::BatchContext
      original_new = context_class.method(:new)
      context_class.define_singleton_method(:new) { |*| expected_value_context }

      begin
        item = Aicoo::RequestQueryContext.within do
          Aicoo::TodayActionBoard.new(per_page: 100).call.items.find do |row|
            row.stable_id == "action_candidate:#{candidate.id}"
          end
        end

        assert item
        assert_equal "吸えログの優先エリアに店舗データを80件追加する", item.concrete_task
        assert_equal "優先エリアの店舗追加（進捗 0/80件・現在0件 → 目標80件）", item.target
        assert_equal "優先エリアの店舗データを残り80件追加する", item.owner_next_step
        assert_includes item.reason, "残り80件"
        assert_not_includes item.stopped_reason.to_s, "対象ページ未特定"
        assert_equal ranking_values, candidate.reload.attributes.slice(*ranking_values.keys)

        get owner_focus_url

        assert_response :success
        assert_select "tr[data-today-item-id='action_candidate:#{candidate.id}']" do |rows|
          text = rows.first.text
          assert_includes text, "店舗データを80件追加する"
          assert_includes text, "進捗 0/80件"
          assert_not_includes text, "対象未特定"
        end
      ensure
        context_class.define_singleton_method(:new) { |*args, **kwargs, &block| original_new.call(*args, **kwargs, &block) }
      end
    end

    test "quality verification candidate shows exact progress and next shop in today" do
      candidate = action_candidates(:nagazakicho_article)
      candidate.update_columns(
        title: "曖昧な旧タイトル",
        status: "idea",
        action_type: "data_preparation",
        generation_source: "business_analyzer",
        immediate_value_yen: 8_000,
        success_probability: 0.4,
        metadata: {
          "quality_verification_plan" => {
            "metric_rule" => Aicoo::ShopQualityVerificationPlan::METRIC_RULE,
            "target_count" => 2,
            "completed_count" => 1,
            "remaining_count" => 1,
            "target_shop_ids" => %w[101 102],
            "completed_shop_ids" => [ "101" ],
            "started_at" => 1.hour.ago.iso8601,
            "target_shops" => [
              { "id" => "101", "name" => "確認済み店舗", "reason" => "喫煙情報が未確認" },
              { "id" => "102", "name" => "次の店舗", "reason" => "最終確認日が未登録" }
            ]
          }
        },
        updated_at: Time.current
      )
      expected_value_context = Aicoo::BusinessExpectedValue::BatchContext.new(Business.real_businesses)
      expected_value_context.define_singleton_method(:suelog_shop_click_inputs) do |start_at:, end_at:|
        { "source" => "test", "total_clicks" => 0, "start_at" => start_at, "end_at" => end_at }
      end
      context_class = Aicoo::BusinessExpectedValue::BatchContext
      original_new = context_class.method(:new)
      context_class.define_singleton_method(:new) { |*| expected_value_context }

      begin
        items = Aicoo::RequestQueryContext.within do
          Aicoo::TodayActionBoard.new(per_page: 100).call.items
        end
        item = items.find { |row| row.stable_id == "action_candidate:#{candidate.id}" }

        assert item
        assert_equal "吸えログの未確認店舗2件を確認する（1/2件）", item.concrete_task
        assert_equal "吸えログの未確認店舗2件（進捗 1/2件）", item.target
        assert_equal "次の店舗を開き、喫煙情報を確認する（残り1件）", item.owner_next_step
        assert_not_includes item.reason, "verified_listings"
        assert_not_includes item.stopped_reason.to_s, "対象ページ未特定"
      ensure
        context_class.define_singleton_method(:new) { |*args, **kwargs, &block| original_new.call(*args, **kwargs, &block) }
      end
    end

    test "excludes tabelog target url and broken article path from today ranking" do
      tabelog = create_today_candidate!(
        title: "食べログを改善する",
        metadata: today_metadata(
          title: "食べログを改善する",
          target: "https://s.tabelog.com/rstLst/cond13-00-01/"
        )
      )
      broken = create_today_candidate!(
        title: "壊れた記事URLを改善する",
        metadata: today_metadata(
          title: "壊れた記事URLを改善する",
          target: "/articles/-smoking"
        )
      )

      get owner_focus_url

      assert_response :success
      assert_not_includes response.body, "https://s.tabelog.com/rstLst/cond13-00-01/"
      assert_not_includes response.body, "/articles/-smoking"
      assert_equal "external_reference_target", tabelog.reload.metadata["today_exclusion_reason"]
      assert_equal "invalid_target", broken.reload.metadata["today_exclusion_reason"]
    end

    test "excludes irrelevant it trend evidence even when target url is nil" do
      irrelevant = create_today_candidate!(
        title: "「吸えログ 比較」 / https://it-trend.jp/log_management/article/84-0008」向けの記事を1本作成する",
        action_type: "new_article_candidate",
        metadata: {
          "execution_mode" => "content_creation",
          "concrete_task" => "「吸えログ 比較」向けの記事を1本作成する",
          "planned_url" => "/articles/suelog-vs-it-trend",
          "url_classification" => "proposed_new",
          "source_query" => "吸えログ 比較",
          "reference_urls" => [ "https://it-trend.jp/log_management/article/84-0008" ],
          "article_plan" => {
            "title" => "ログ管理システム比較から学ぶ"
          },
          "action_plan" => {
            "summary" => "「吸えログ 比較」向けの記事を1本作成する",
            "target" => "未作成",
            "owner_next_step" => "記事案を確認する",
            "execution_steps" => [ "記事案を確認する" ],
            "execution_units" => [ { "label" => "記事案を確認する" } ]
          }
        }
      )
      valid = create_today_candidate!(
        title: "吸えログと食べログの比較記事を1本作成する",
        action_type: "new_article_candidate",
        immediate_value_yen: 40_000,
        metadata: {
          "execution_mode" => "content_creation",
          "concrete_task" => "吸えログと食べログの比較記事を1本作成する",
          "planned_url" => "/articles/suelog-vs-tabelog",
          "url_classification" => "proposed_new",
          "source_query" => "吸えログ 比較",
          "reference_urls" => [ "https://s.tabelog.com/rstLst/cond13-00-01/" ],
          "action_plan" => {
            "summary" => "吸えログと食べログの比較記事を1本作成する",
            "target" => "未作成",
            "owner_next_step" => "記事案を確認する",
            "execution_steps" => [ "記事案を確認する" ],
            "execution_units" => [ { "label" => "記事案を確認する" } ]
          }
        }
      )

      get owner_focus_url

      assert_response :success
      assert_not_includes response.body, irrelevant.title
      assert_includes response.body, valid.title
    end

    test "shows unrealistic expected profit from Today with warning" do
      candidate = create_today_candidate!(
        title: "SEOタイトルを1件修正する",
        immediate_value_yen: 14_468_211,
        success_probability: 1,
        action_type: "seo_improvement",
        metadata: today_metadata(title: "SEOタイトルを1件修正する").merge(
          "value_model" => {
            "raw_expected_value_yen" => 14_468_211,
            "adjusted_expected_value_yen" => 14_468_211,
            "confidence" => 0.2,
            "evidence_level" => "low",
            "outlier_ratio" => 80,
            "valuation_review_required" => true
          }
        )
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, "SEOタイトルを1件修正する"
      assert_includes response.body, "期待値要確認"
      assert_nil candidate.reload.metadata["today_exclusion_reason"]
      assert_includes candidate.metadata.fetch("today_quality_warnings"), "期待値要確認"
    end

    test "shows zero value action candidates when they are unexecuted and otherwise valid" do
      candidate = create_today_candidate!(
        title: "梅田の店舗一覧を確認する",
        immediate_value_yen: 0,
        expected_profit_yen: 0,
        expected_revenue_value_yen: 0,
        expected_total_value_yen: 0
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, candidate.title
      assert_nil candidate.reload.metadata["today_exclusion_reason"]
    end

    test "groups similar new businesses and hides non actionable exploring businesses" do
      Business.create!(
        name: "無料テンプレート比較の検証事業",
        status: "exploring",
        business_type: "exploration",
        created_by_aicoo: true,
        metadata: {
          "source_query" => "無料テンプレート 比較",
          "expected_value_yen" => 50_000,
          "success_probability" => 0.4,
          "validation_plan" => "LPで検証",
          "owner_next_step" => "代表案を選ぶ"
        }
      )
      Business.create!(
        name: "無料テンプレート利用者を集める検証事業",
        status: "exploring",
        business_type: "exploration",
        created_by_aicoo: true,
        metadata: {
          "source_query" => "無料テンプレート 利用者を集める",
          "expected_value_yen" => 45_000,
          "success_probability" => 0.35,
          "validation_plan" => "LPで検証",
          "owner_next_step" => "代表案を選ぶ"
        }
      )
      Business.create!(
        name: "次の作業がない検証事業",
        status: "exploring",
        business_type: "exploration",
        created_by_aicoo: true
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, "無料テンプレート関連の検証事業を整理する"
      assert_includes response.body, "類似候補 2件"
      assert_not_includes response.body, "次の作業がない検証事業"
      assert_includes response.body, "代表Business"
    end

    test "shows twenty Today actions per page and keeps global rank on page two" do
      candidates = 45.times.map do |index|
        create_today_candidate!(
          title: "梅田の未確認店舗を#{index + 1}件確認済みにする",
          immediate_value_yen: 100_000 - index,
          metadata: today_metadata(
            title: "梅田の未確認店舗を#{index + 1}件確認済みにする",
            target: "梅田 / 未確認店舗 #{index + 1}"
          )
        )
      end

      get owner_focus_url

      assert_response :success
      assert_equal 20, today_item_ids(response.body).size
      assert_includes response.body, "次ページ"
      assert_equal "action_candidate:#{candidates.first.id}", today_item_ids(response.body).first
      assert_not_includes response.body, "梅田の未確認店舗を21件確認済みにする"
      assert_includes response.body, "全45件中 1〜20件を表示"
      assert_includes response.body, "1 / 3ページ"

      get owner_focus_url(today_actions_page: 2)

      assert_response :success
      assert_equal 20, today_item_ids(response.body).size
      assert_equal "action_candidate:#{candidates[20].id}", today_item_ids(response.body).first
      assert_includes response.body, "<td class=\"number\">21</td>"
      assert_includes response.body, "前ページ"
      assert_includes response.body, "全45件中 21〜40件を表示"
      assert_includes response.body, "2 / 3ページ"

      get owner_focus_url(today_actions_page: 3)

      assert_response :success
      assert_equal 5, today_item_ids(response.body).size
      assert_equal "action_candidate:#{candidates[40].id}", today_item_ids(response.body).first
      assert_includes response.body, "<td class=\"number\">41</td>"
      assert_includes response.body, "全45件中 41〜45件を表示"
      assert_includes response.body, "3 / 3ページ"
      assert_includes response.body, "<span class=\"button secondary disabled\">次ページ</span>"
    end

    test "Today pagination uses today_actions_page without changing home_actions_page" do
      25.times do |index|
        create_today_candidate!(
          title: "難波の確認済み店舗を#{index + 1}件増やす",
          immediate_value_yen: 100_000 - index,
          metadata: today_metadata(
            title: "難波の確認済み店舗を#{index + 1}件増やす",
            target: "難波 / 確認済み #{index + 1}"
          )
        )
      end

      get owner_focus_url(today_actions_page: 2, home_actions_page: 7)

      assert_response :success
      assert_includes response.body, "today_actions_page=1"
      assert_includes response.body, "home_actions_page=7"
    end

    test "does not show action candidates for deleted business in Today" do
      business = Business.create!(name: "削除済み検証事業", status: "exploring")
      candidate = create_today_candidate!(
        business:,
        title: "削除済み事業の確認作業",
        immediate_value_yen: 100_000,
        metadata: today_metadata(
          title: "削除済み事業の確認作業",
          target: "削除済み事業"
        )
      )
      business.soft_delete!(reason: "SERP誤生成", actor: "owner", source: "test")

      get owner_focus_url

      assert_response :success
      assert_not_includes today_item_ids(response.body), "action_candidate:#{candidate.id}"
      assert_not_includes response.body, "削除済み事業の確認作業"
    end

    test "does not create fallback Today item for data backed business with no visible candidate" do
      ActionCandidate.delete_all
      business = businesses(:suelog)
      business.business_metric_dailies.where(recorded_on: Date.current).delete_all
      business.business_metric_dailies.create!(
        recorded_on: Date.current,
        impressions: 120,
        clicks: 4,
        sessions: 20,
        pageviews: 35
      )

      assert_no_difference("ActionCandidate.where(business: business, generation_source: 'business_analyzer').count") do
        get owner_focus_url
      end

      assert_response :success
      assert_not_includes response.body, "要具体化"
      assert_not_includes response.body, "#{business.name}の分析データから次のTODOを1件具体化する"
    end

    test "shows code revision candidate when it is unexecuted" do
      candidate = ActionCandidate.create!(
        business: businesses(:suelog),
        title: "自動で実行できるコード改修",
        status: "idea",
        action_type: "ui_improvement",
        generation_source: "business_analyzer",
        immediate_value_yen: 20_000,
        expected_hours: 1,
        success_probability: 0.5,
        evaluation_reason: "Codexで自動実行できるためTodayには出さない",
        metadata: {
          "execution_mode" => "code_revision",
          "concrete_task" => "流入上位ページにCTAを追加する",
          "action_plan" => {
            "summary" => "流入上位ページにCTAを追加する",
            "target" => "流入上位ページ",
            "execution_steps" => [ "CTAを追加する" ],
            "execution_units" => [ { "label" => "CTAを追加する" } ]
          }
        }
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, candidate.title
      assert_nil candidate.reload.metadata["today_exclusion_reason"]
    end

    test "does not show executed action candidates in Today" do
      candidate = create_today_candidate!(title: "実行済みの店舗確認")
      candidate.mark_executed!(executed_by: "test")

      get owner_focus_url

      assert_response :success
      assert_not_includes response.body, candidate.title
    end

    test "shows multiple suelog site insight candidates ordered by expected value" do
      high = create_today_candidate!(
        title: "梅田の居酒屋店舗を20件追加する",
        immediate_value_yen: 120_000,
        expected_hours: 5,
        success_probability: 0.55,
        metadata: suelog_metadata("梅田の居酒屋店舗を20件追加する", expected_score: 900)
      )
      middle = create_today_candidate!(
        title: "東通り 居酒屋 喫煙可のtitle/metaを改善する",
        immediate_value_yen: 80_000,
        expected_hours: 1.2,
        success_probability: 0.36,
        metadata: suelog_metadata("東通り 居酒屋 喫煙可のtitle/metaを改善する", expected_score: 650)
      )
      low = create_today_candidate!(
        title: "梅田で喫煙できるバーまとめ記事を作成する",
        immediate_value_yen: 30_000,
        expected_hours: 3,
        success_probability: 0.34,
        metadata: suelog_metadata("梅田で喫煙できるバーまとめ記事を作成する", expected_score: 300)
      )

      get owner_focus_url

      assert_response :success
      assert_includes response.body, high.title
      assert_includes response.body, middle.title
      assert_includes response.body, low.title
      assert_operator response.body.index(high.title), :<, response.body.index(middle.title)
      assert_operator response.body.index(middle.title), :<, response.body.index(low.title)
    end

    test "orders unexecuted actions by expected value then success probability" do
      lower_probability = create_today_candidate!(
        title: "同期待値で成功率が低い施策",
        immediate_value_yen: 100_000,
        success_probability: 0.4,
        metadata: today_metadata(title: "同期待値で成功率が低い施策").merge(
          "action_value_model" => {
            "expected_value_if_action_yen" => 40_000,
            "expected_value_if_no_action_yen" => 0,
            "execution_cost_yen" => 0
          }
        )
      )
      higher_probability = create_today_candidate!(
        title: "同期待値で成功率が高い施策",
        immediate_value_yen: 50_000,
        success_probability: 0.8,
        metadata: today_metadata(title: "同期待値で成功率が高い施策").merge(
          "action_value_model" => {
            "expected_value_if_action_yen" => 40_000,
            "expected_value_if_no_action_yen" => 0,
            "execution_cost_yen" => 0
          }
        )
      )

      get owner_focus_url

      assert_response :success
      ids = today_item_ids(response.body)
      assert_operator ids.index("action_candidate:#{higher_probability.id}"), :<, ids.index("action_candidate:#{lower_probability.id}")
    end

    test "non ready codex candidate is displayed as preparation and not auto execution" do
      candidate = create_today_candidate!(
        title: "吸えログの競合が強いキーワードを改善する",
        action_type: "seo_improvement",
        execution_prompt: "競合が強いキーワードを改善してください。",
        metadata: {
          "execution_mode" => "code_revision",
          "codex_eligible" => true,
          "auto_revision" => true,
          "concrete_task" => "吸えログの競合が強いキーワードを改善する"
        }
      )
      candidate.update_columns(
        action_type: "seo_improvement",
        execution_prompt: "競合が強いキーワードを改善してください。",
        metadata: candidate.metadata.merge(
          "execution_mode" => "code_revision",
          "codex_eligible" => true,
          "auto_revision" => true,
          "concrete_task" => "吸えログの競合が強いキーワードを改善する"
        ),
        updated_at: Time.current
      )

      item = Aicoo::TodayActionBoard.new.call.items.find { |row| row.record == candidate }

      assert_equal "対象特定", item.execution_mode_label
      assert_equal false, item.codex_target
      assert_equal false, item.auto_execution
      assert_equal "GSCから表示100以上・順位11〜20位のQueryを特定する", item.owner_next_step
      assert_includes item.stopped_reason, "対象ページ未特定"
    end

    test "needs metric candidate is displayed as measurement target preparation" do
      candidate = create_today_candidate!(
        title: "電話・地図・アフィリエイト導線を5ページに追加する",
        action_type: "seo_improvement",
        execution_prompt: "電話・地図・アフィリエイト導線を5ページに追加してください。",
        metadata: {
          "execution_mode" => "code_revision",
          "codex_eligible" => true,
          "auto_revision" => true,
          "target_url" => "/",
          "concrete_task" => "電話・地図・アフィリエイト導線を5ページに追加する",
          "target_files" => [ "app/views/articles/show.html.erb" ],
          "completion_criteria" => [ "導線が追加されていること" ],
          "before" => "導線なし",
          "after" => "導線あり"
        }
      )
      candidate.update_columns(
        action_type: "seo_improvement",
        execution_prompt: "電話・地図・アフィリエイト導線を5ページに追加してください。",
        metadata: candidate.metadata.merge(
          "execution_mode" => "code_revision",
          "codex_eligible" => true,
          "auto_revision" => true,
          "target_url" => "/",
          "concrete_task" => "電話・地図・アフィリエイト導線を5ページに追加する",
          "target_files" => [ "app/views/articles/show.html.erb" ],
          "completion_criteria" => [ "導線が追加されていること" ],
          "before" => "導線なし",
          "after" => "導線あり"
        ),
        updated_at: Time.current
      )

      item = Aicoo::TodayActionBoard.new.call.items.find { |row| row.record == candidate }

      assert_equal "計測対象特定", item.execution_mode_label
      assert_equal false, item.codex_target
      assert_equal false, item.auto_execution
      assert_equal "clicksが10以上でphone/map/affiliate_clicksが0のページを5件特定する", item.owner_next_step
      assert_includes item.stopped_reason, "対象Metric未特定"
    end

    test "ready candidate only shows auto execution when business is automatic" do
      business = businesses(:suelog)
      business.update!(auto_revision_mode: "automatic")
      candidate = create_today_candidate!(
        title: "梅田 喫煙 カフェのtitleを改善する",
        action_type: "seo_improvement",
        execution_prompt: "SEOタイトルを旧タイトルから新タイトルへ変更してください。",
        metadata: {
          "execution_mode" => "code_revision",
          "target_url" => "/",
          "target_query" => "梅田 喫煙 カフェ",
          "concrete_task" => "SEOタイトルとmeta descriptionを改善する",
          "target_files" => [ "app/views/articles/show.html.erb" ],
          "completion_criteria" => [ "SEOタイトルが変更されていること" ],
          "before" => "旧タイトル",
          "after" => "新タイトル",
          "codex_eligible" => true,
          "auto_revision" => true
        }
      )

      item = Aicoo::TodayActionBoard.new.call.items.find { |row| row.record == candidate }

      assert_equal "Codex改修", item.execution_mode_label
      assert_equal true, item.codex_target
      assert_equal true, item.auto_execution
    end

    private

    def create_stuck_daily_run!(target_date:)
      run = AicooDailyRun.create!(
        target_date:,
        status: "stuck",
        source: "cron",
        started_at: 1.hour.ago,
        error_message: "business_metrics_import timeout"
      )
      run.aicoo_daily_run_steps.create!(
        step_name: "business_metrics_import",
        status: "running",
        started_at: run.started_at,
        error_message: "business_metrics_import timeout"
      )
      run
    end

    def suelog_metadata(title, expected_score:)
      {
        "suelog_site_insights" => true,
        "execution_mode" => "data_operation",
        "concrete_task" => title,
        "expected_score" => expected_score,
        "roi_score" => expected_score / 2,
        "work_cost" => 5,
        "recommended_action" => "店舗追加優先",
        "action_plan" => {
          "summary" => title,
          "target" => "梅田 / 居酒屋",
          "owner_next_step" => title,
          "execution_steps" => [ title ],
          "execution_units" => [ { "label" => title, "target_amount" => 20 } ]
        },
        "execution_units" => [ { "label" => title, "target_amount" => 20 } ]
      }
    end

    def today_metadata(title:, target: "梅田 / 未確認店舗")
      {
        "execution_mode" => "manual_operation",
        "concrete_task" => title,
        "action_plan" => {
          "summary" => title,
          "target" => target,
          "target_url_or_identifier" => target,
          "owner_next_step" => "対象を開く",
          "execution_steps" => [ "対象を開く" ],
          "execution_units" => [ { "label" => title } ]
        },
        "execution_units" => [ { "label" => title } ]
      }
    end

    def create_today_candidate!(attributes = {})
      title = attributes.fetch(:title, "梅田の未確認店舗を30件確認済みにする")
      ActionCandidate.create!(
        {
          business: businesses(:suelog),
          title:,
          status: "approved",
          action_type: "seo_improvement",
          generation_source: "business_analyzer",
          immediate_value_yen: 50_000,
          expected_hours: 1,
          success_probability: 0.7,
          evaluation_reason: "流入上位ページの確認済み率が低いため。",
          metadata: {
            "execution_mode" => "manual_operation",
            "concrete_task" => title,
            "action_plan" => {
              "summary" => title,
              "target" => "梅田 / 未確認店舗",
              "owner_next_step" => "対象店舗リストを開く",
              "execution_steps" => [ "対象店舗リストを開く", "確認済みに更新する" ],
              "execution_units" => [
                {
                  "label" => title,
                  "area" => "梅田",
                  "target_amount" => 30,
                  "estimated_minutes" => 90
                }
              ]
            },
            "execution_units" => [
              {
                "label" => title,
                "area" => "梅田",
                "target_amount" => 30,
                "estimated_minutes" => 90
              }
            ]
          }
        }.merge(attributes)
      )
    end

    def today_item_ids(body)
      body.scan(/data-today-item-id="([^"]+)"/).flatten
    end
  end
end
