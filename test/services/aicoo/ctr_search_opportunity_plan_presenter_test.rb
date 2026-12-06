require "test_helper"

module Aicoo
  class CtrSearchOpportunityPlanPresenterTest < ActiveSupport::TestCase
    def opportunity(kind:, url: nil, query: nil)
      CtrSearchOpportunities::Opportunity.new(url, query, 100.to_d, 2.to_d, 0.02.to_d, 8.to_d, nil, nil, false, kind, 2, [ "梅田 カフェ" ])
    end

    test "explains current suelog format and a conditional shared template change" do
      business = businesses(:cards)
      business.gsc_site_url = "sc-domain:suelog.jp"
      plan = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :shop_template), business: business)

      assert_includes plan.current_state_label, "店舗名・地域・業種・喫煙情報"
      assert_includes plan.steps.join, "店舗名【確認済みの喫煙情報】"
      assert_includes plan.steps.join, "喫煙情報確認中"
      assert_includes plan.completion_label, "28日後"
    end

    test "does not claim suelog implementation for other businesses" do
      business = businesses(:cards)
      business.gsc_site_url = "sc-domain:example.com"
      plan = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :shop_template), business: business)

      assert_includes plan.current_state_label, "確認できません"
      assert_not_includes plan.steps.join, "吸えログ"
      assert_not_includes plan.steps.join, "喫煙情報"
    end

    test "page title is explicitly a draft and requires matching page content" do
      business = businesses(:cards)
      plan = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :page, url: "https://example.com/article", query: "梅田 カフェ"), business: business)

      assert_equal "https://example.com/article", plan.target_label
      assert_includes plan.steps.join, "タイトル案"
      assert_includes plan.steps.join, "ページにない内容は書かない"
      assert_includes plan.current_state_label, "確認できません"
    end
  end
end
