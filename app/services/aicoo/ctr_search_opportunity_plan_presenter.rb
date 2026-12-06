require "uri"

module Aicoo
  class CtrSearchOpportunityPlanPresenter
    def initialize(opportunity, business:)
      @opportunity = opportunity
      @business = business
    end

    def title
      shop_template? ? "店舗詳細の検索結果を共通で見直す" : "「#{opportunity.query}」の検索結果を見直す"
    end

    def target_label
      shop_template? ? "店舗詳細の共通テンプレート（保存済みデータ #{opportunity.page_count}店舗）" : opportunity.url
    end

    def current_state_label
      if shop_template? && suelog?
        "確認済みコードでは、店舗名・地域・業種・喫煙情報からタイトルを自動生成しています。"
      else
        "検索結果の実際のタイトル・説明文はGSCデータからは確認できません。"
      end
    end

    def steps
      if shop_template? && suelog?
        [
          "検索語の例（#{opportunity.example_queries.join(' / ')}）で実際の検索結果を確認し、喫煙情報が伝わるか確認する。",
          "共通タイトルの変更案: 「店舗名【確認済みの喫煙情報】｜地域の業種｜吸えログ」。現在の「店舗名｜地域の業種【喫煙情報】｜吸えログ」と表示順を比較する。",
          "喫煙情報が未確認の店舗は「喫煙情報確認中」のままにし、実際の情報と異なる表現を使わない。",
          "共通meta descriptionも確認し、店舗名・地域・確認済みの喫煙情報が正しく表示されるようにする。"
        ]
      elsif shop_template?
        [
          "検索語の例（#{opportunity.example_queries.join(' / ')}）で実際の検索結果と店舗詳細を確認する。",
          "店舗詳細の共通タイトル・説明文を確認し、店舗名・地域・提供内容など、ページで確認できる情報を分かりやすい順に表示する案を作る。",
          "共通テンプレートの修正だけで反映できるか確認し、未確認の内容は掲載しない。"
        ]
      else
        [
          "対象ページと「#{opportunity.query}」の検索結果を開き、現在表示されているタイトル・説明文とページ内容を確認する。",
          "タイトル案: 「#{opportunity.query}｜ページの内容を表す言葉｜#{business.name}」。検索語が内容と一致する場合だけ使い、ページにない内容は書かない。",
          "説明文に、対象ページで確認できる内容と、その検索語で探している人に役立つ情報を具体的に入れる。"
        ]
      end
    end

    def completion_label
      "変更後、同じ対象・検索語のGSC表示回数・CTR・クリック数を28日後に変更前と比較する。検索順位や検索結果の表示は変動します。"
    end

    private

    attr_reader :opportunity, :business

    def shop_template?
      opportunity.kind == :shop_template
    end

    def suelog?
      site = business.gsc_site_url.to_s
      host = site.start_with?("sc-domain:") ? site.delete_prefix("sc-domain:") : URI.parse(site).host
      host.to_s.downcase == "suelog.jp"
    rescue URI::InvalidURIError
      false
    end
  end
end
