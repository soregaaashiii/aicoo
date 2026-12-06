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

    test "search query is not presented as the article title" do
      business = businesses(:cards)
      plan = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :page, url: "https://example.com/article", query: "梅田 カフェ"), business: business)

      assert_equal "https://example.com/article", plan.target_label
      assert_equal "検索語「梅田 カフェ」で表示されたページ（/article）のCTRを見直す", plan.title
      assert_includes plan.steps.join, "検索語は記事名ではありません"
      assert_not_includes plan.steps.join, "ページの内容を表す言葉"
      assert_includes plan.current_state_label, "確認できません"
    end

    test "same query for different pages remains distinguishable without treating it as an article name" do
      business = businesses(:cards)
      first = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :page, url: "https://suelog.jp/articles/first", query: "aqua"), business: business)
      second = CtrSearchOpportunityPlanPresenter.new(opportunity(kind: :page, url: "https://suelog.jp/articles/second", query: "aqua"), business: business)

      assert_includes first.title, "検索語「aqua」"
      assert_includes first.title, "/articles/first"
      assert_includes second.title, "/articles/second"
      assert_not_equal first.title, second.title
      assert_not_includes first.title, "記事「aqua」"
    end
  end
end
