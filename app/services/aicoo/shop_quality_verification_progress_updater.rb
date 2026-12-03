module Aicoo
  class ShopQualityVerificationProgressUpdater
    SOURCE_APPS = %w[suelog sue-log 吸えログ].freeze
    ACTIVITY_TYPES = %w[smoking_verified].freeze

    Result = Data.define(:matched_count, :updated_count, :completed_count)

    class << self
      def call(activity_log:)
        return empty_result unless relevant_activity?(activity_log)

        new(activity_log.business).call
      end

      def sync_business!(business)
        new(business).call
      end

      private

      def relevant_activity?(activity_log)
        activity_log.activity_type.to_s.in?(ACTIVITY_TYPES) &&
          activity_log.resource_type == "Shop" &&
          activity_log.source_app.to_s.in?(SOURCE_APPS)
      end

      def empty_result
        Result.new(matched_count: 0, updated_count: 0, completed_count: 0)
      end
    end

    def initialize(business)
      @business = business
    end

    def call
      candidates = candidate_scope.to_a
      updated_count = 0
      completed_count = 0

      candidates.each do |candidate|
        completed = sync_candidate!(candidate)
        updated_count += 1
        completed_count += 1 if completed
      rescue StandardError => e
        Rails.logger.warn(
          "[ShopQualityVerificationProgress] sync failed candidate_id=#{candidate.id} " \
          "business_id=#{business.id} error=#{e.class}: #{e.message}"
        )
      end

      Result.new(matched_count: candidates.size, updated_count: updated_count, completed_count: completed_count)
    end

    private

    attr_reader :business

    def candidate_scope
      business.action_candidates.active_for_ranking.where(
        <<~SQL.squish,
          metadata ->> 'metric_rule' = :metric_rule OR
          metadata ? 'quality_verification_plan' OR
          metadata -> 'evidence' ->> 'issue_type' = :issue_type OR
          metadata -> 'opportunity' ->> 'opportunity_type' = :issue_type
        SQL
        metric_rule: ShopQualityVerificationPlan::METRIC_RULE,
        issue_type: "verification_gap"
      )
    end

    def sync_candidate!(candidate)
      completed_now = false

      candidate.with_lock do
        candidate.reload
        next false if candidate.status.to_s.in?(ActionCandidate::INACTIVE_STATUSES)

        plan = ShopQualityVerificationPlan.for_candidate(candidate) || build_plan_for(candidate)
        next false unless plan

        completed_ids = completed_shop_ids(plan)
        completed_at = plan.completed_at
        completed_at ||= Time.current.iso8601 if completed_ids.size >= plan.target_count
        updated_plan = plan.with_completed_shop_ids(completed_ids, completed_at:)
        persist_plan!(candidate, updated_plan)
        next false unless updated_plan.completed?

        candidate.reload.mark_executed!(
          executed_by: "shop_activity",
          registered_count: updated_plan.completed_count,
          completion_source: "shop_quality_verification_progress",
          result_summary: "対象店舗#{updated_plan.completed_count}件の確認Activityが記録されたため、自動完了しました。"
        )
        cancel_open_revision_tasks!(candidate)
        completed_now = true
      end

      completed_now
    end

    def build_plan_for(candidate)
      metadata = candidate.metadata.to_h.deep_stringify_keys
      query = metadata.dig("evidence", "query").presence ||
        metadata["source_query"].presence ||
        metadata.dig("opportunity", "target", "query").presence ||
        metadata["target"].presence
      ShopQualityVerificationPlan.build(
        business: business,
        query: query,
        started_at: candidate.created_at
      )
    end

    def completed_shop_ids(plan)
      business.business_activity_logs
        .where(source_app: SOURCE_APPS, activity_type: ACTIVITY_TYPES, resource_type: "Shop")
        .where(resource_id: plan.target_shop_ids)
        .where(occurred_at: plan.started_at..Time.current)
        .distinct
        .pluck(:resource_id)
        .map(&:to_s)
    end

    def persist_plan!(candidate, plan)
      metadata = candidate.metadata.to_h.deep_stringify_keys
      metadata["metric_rule"] = ShopQualityVerificationPlan::METRIC_RULE
      metadata["quality_verification_plan"] = plan.metadata
      metadata["target_shop_ids"] = plan.target_shop_ids
      metadata["execution_units"] = plan.execution_units
      metadata["concrete_task"] = plan.title
      metadata["owner_next_step"] = plan.owner_next_step
      metadata["evidence"] = metadata.fetch("evidence", {}).to_h.merge(plan.evidence)
      metadata["action_plan"] = metadata.fetch("action_plan", {}).to_h.merge(
        "summary" => plan.title,
        "goal" => plan.expected_effect,
        "execution_steps" => plan.execution_steps,
        "owner_output" => plan.owner_next_step,
        "execution_mode" => "manual_operation",
        "execution_units" => plan.execution_units,
        "target" => plan.target_label,
        "target_type" => "shop",
        "target_url_or_identifier" => plan.target_label
      )

      candidate.update_columns(
        title: plan.title,
        description: plan.expected_effect,
        metadata: metadata,
        updated_at: Time.current
      )
    end

    def cancel_open_revision_tasks!(candidate)
      candidate.auto_revision_tasks.active.find_each do |task|
        task.update_columns(
          status: "canceled",
          metadata: task.metadata.to_h.merge(
            "canceled_reason" => "shop_quality_verification_target_completed",
            "canceled_at" => Time.current.iso8601
          ),
          updated_at: Time.current
        )
      end
    end
  end
end
