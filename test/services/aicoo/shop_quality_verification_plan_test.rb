require "test_helper"

module Aicoo
  class ShopQualityVerificationPlanTest < ActiveSupport::TestCase
    ShopRow = Struct.new(
      :id,
      :name,
      :area,
      :genre,
      :smoking_unverified,
      :smoking_area,
      :smoking_type,
      :last_confirmed_on,
      :hold_reason,
      keyword_init: true
    )

    test "turns verification gap into fifteen named shop targets" do
      plan = build_plan

      assert_equal 15, plan.target_count
      assert_equal (1..15).map(&:to_s), plan.target_shop_ids
      assert_equal "吸えログの未確認店舗15件を確認する（0/15件）", plan.title
      assert_equal "店舗1を開き、喫煙情報を確認する（残り15件）", plan.owner_next_step
      assert_equal 15, plan.execution_units.size
      assert_equal "https://suelog.jp/shops/1", plan.targets.first.public_url
      assert_equal "https://suelog.jp/panel_8m4k/shops/1/edit", plan.targets.first.admin_url
      assert_equal "喫煙情報が未確認 / 喫煙区分が不明 / 最終確認日が未登録", plan.targets.first.reason
      assert_not_includes plan.reason, "verified_listings"
      assert_not_includes plan.expected_effect, "fresh_content"
    end

    test "restores saved targets and updates progress without selecting them again" do
      candidate = action_candidates(:nagazakicho_article)
      candidate.metadata = { "quality_verification_plan" => build_plan.metadata }

      restored = ShopQualityVerificationPlan.for_candidate(candidate)
      progressed = restored.with_completed_shop_ids(%w[1 2 2 not-a-target])

      assert_equal 2, progressed.completed_count
      assert_equal 13, progressed.remaining_count
      assert_equal "店舗3を開き、喫煙情報を確認する（残り13件）", progressed.owner_next_step
      assert_equal true, progressed.execution_units.first.fetch("completed")
      assert_equal false, progressed.execution_units.third.fetch("completed")
    end

    private

    def build_plan
      ShopQualityVerificationPlan.build(
        business: businesses(:suelog),
        query: nil,
        shops: (1..15).map do |id|
          ShopRow.new(
            id: id,
            name: "店舗#{id}",
            area: "梅田",
            genre: "居酒屋",
            smoking_unverified: true,
            smoking_area: ::Suelog::Shop::UNKNOWN_SMOKING_AREA,
            smoking_type: ::Suelog::Shop::UNKNOWN_SMOKING_TYPE,
            last_confirmed_on: nil,
            hold_reason: nil
          )
        end,
        started_at: Time.zone.parse("2026-12-01 09:00:00")
      )
    end
  end
end
