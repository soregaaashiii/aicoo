require "test_helper"

module Aicoo
  class ActionExpansionStepFormatterTest < ActiveSupport::TestCase
    test "turns legacy ctr placeholders into concrete instructions" do
      steps = [
        "対象ページ 対象ページ を開く",
        "対象KW 吸えログ 比較 の検索意図を確認する",
        "SEOタイトルに主要KWと具体的なエリア・用途を含める",
        "meta descriptionに喫煙情報・エリア情報・行動導線を入れる",
        "冒頭文に対象KWとユーザーの探している条件を追記する"
      ]

      result = ActionExpansionStepFormatter.call_all(
        steps,
        target_keyword: "吸えログ 比較"
      )

      assert_equal "GSCで検索キーワード「吸えログ 比較」の表示先URLを確認し、そのページを開く", result[0]
      assert_equal "Googleで「吸えログ 比較」を検索し、上位ページの見出しからユーザーが知りたい内容を3点特定する", result[1]
      assert_equal "SEOタイトルに「吸えログ 比較」を自然に1回含め、何が分かるページか伝わる文言へ変更する", result[2]
      assert_equal "meta descriptionに「吸えログ 比較」を含め、ページで分かる内容とクリック後にできることを120文字前後で記載する", result[3]
      assert_equal "冒頭文に「吸えログ 比較」で訪れた人が知りたい条件と、このページで分かる結論を追記する", result[4]
      refute_includes result.join(" "), "対象KW"
    end

    test "uses an existing target url instead of asking the user to identify a page" do
      result = ActionExpansionStepFormatter.call(
        "対象ページ 対象ページ を開く",
        target_keyword: "梅田 喫煙 居酒屋",
        target_url: "/articles/umeda-smoking"
      )

      assert_equal "/articles/umeda-smokingを開く", result
    end
  end
end
