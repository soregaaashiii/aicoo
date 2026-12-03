require "test_helper"

module Aicoo
  class ShopQualityVerificationProgressUpdaterTest < ActiveSupport::TestCase
    setup do
      @business = businesses(:suelog)
      @candidate = action_candidates(:nagazakicho_article)
      @candidate.update_columns(
        title: "吸えログの未確認店舗3件を確認する（0/3件）",
        description: "確認済み店舗情報を3件増やす",
        action_type: "data_preparation",
        status: "idea",
        metadata: {
          "metric_rule" => ShopQualityVerificationPlan::METRIC_RULE,
          "quality_verification_plan" => plan_metadata,
          "evidence" => { "issue_type" => "verification_gap" }
        },
        created_at: 1.hour.ago,
        updated_at: 1.hour.ago
      )
      @candidate.reload
    end

    test "counts unique verification activities for target shops only" do
      insert_activity(resource_id: "101")
      insert_activity(resource_id: "101", idempotency_key: "101-again")
      insert_activity(resource_id: "999")
      insert_activity(resource_id: "102", activity_type: "shop_profile_updated")

      result = ShopQualityVerificationProgressUpdater.sync_business!(@business)

      progress = @candidate.reload.metadata.fetch("quality_verification_plan")
      assert_equal 1, result.updated_count
      assert_equal [ "101" ], progress.fetch("completed_shop_ids")
      assert_equal 1, progress.fetch("completed_count")
      assert_equal 2, progress.fetch("remaining_count")
      assert_equal "idea", @candidate.status
      assert_includes @candidate.title, "1/3件"
    end

    test "completes through existing action result path when all targets are verified" do
      %w[101 102 103].each { |id| insert_activity(resource_id: id) }

      result = ShopQualityVerificationProgressUpdater.sync_business!(@business)

      @candidate.reload
      assert_equal 1, result.completed_count
      assert_equal "done", @candidate.status
      assert_equal "completed", @candidate.action_execution.status
      assert_equal 3, @candidate.action_result.metadata.dig("action_candidate_completion", "registered_count")
      assert_equal "shop_quality_verification_progress", @candidate.metadata.fetch("execution_record_source")
      assert @candidate.metadata.dig("quality_verification_plan", "completed_at").present?
    end

    test "smoking verified callback updates progress without manual completion" do
      BusinessActivityLog.record!(
        business: @business,
        attributes: activity_attributes(resource_id: "101")
      )

      progress = @candidate.reload.metadata.fetch("quality_verification_plan")
      assert_equal [ "101" ], progress.fetch("completed_shop_ids")
      assert_equal 1, progress.fetch("completed_count")
    end

    private

    def plan_metadata
      {
        "metric_rule" => ShopQualityVerificationPlan::METRIC_RULE,
        "target_count" => 3,
        "completed_count" => 0,
        "remaining_count" => 3,
        "target_shop_ids" => %w[101 102 103],
        "completed_shop_ids" => [],
        "target_shops" => %w[101 102 103].map do |id|
          {
            "id" => id,
            "name" => "確認対象#{id}",
            "area" => "梅田",
            "genre" => "居酒屋",
            "reason" => "喫煙情報が未確認",
            "public_url" => "https://suelog.jp/shops/#{id}",
            "admin_url" => "https://suelog.jp/panel_8m4k/shops/#{id}/edit"
          }
        end,
        "verification_fields" => ShopQualityVerificationPlan::VERIFICATION_FIELDS,
        "started_at" => 1.hour.ago.iso8601
      }
    end

    def insert_activity(resource_id:, idempotency_key: nil, activity_type: "smoking_verified")
      now = Time.current
      BusinessActivityLog.insert_all!([ {
        business_id: @business.id,
        source_app: "suelog",
        activity_type: activity_type,
        resource_type: "Shop",
        resource_id: resource_id,
        title: "喫煙情報を確認",
        occurred_at: now,
        detected_at: now,
        changed_fields: {},
        before_snapshot: {},
        after_snapshot: {},
        metadata: {},
        source_method: "logger",
        evaluation_status: "pending",
        idempotency_key: idempotency_key || "verified-#{resource_id}",
        created_at: now,
        updated_at: now
      } ])
    end

    def activity_attributes(resource_id:)
      {
        source_app: "suelog",
        activity_type: "smoking_verified",
        resource_type: "Shop",
        resource_id: resource_id,
        title: "喫煙情報を確認",
        occurred_at: Time.current,
        idempotency_key: "verified-callback-#{resource_id}"
      }
    end
  end
end
