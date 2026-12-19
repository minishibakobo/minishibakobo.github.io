# 微芝工房 / MINISHIBAKOBO

微芝工房のホームページ。https://minishibakobo.github.io/

## 仕組み

- `timeline.jsonl` が活動記録のソース。1行1 entry、追記は1行足すだけ。
- `build.rb`が`dist/`に静的サイトを生成する。GitHub APIは`gh api`で呼ぶ。
- ニュース、ポートフォリオ、最近更新したrepoは、Funicularのcomponent（`funicular/`）が描く。ビルド時に`Funicular::SSR.render`でHTMLにし、ブラウザではPicoRuby.wasmが同じcomponentでhydrateする。Funicularは`build.rb`の`FUNICULAR_SHA`に固定したpicoruby/funicularのcommit（tag 0.5.2）を`vendor/funicular`へ取得してsourceを読み、同じcommitに入っているPicoRuby.wasmを`dist/picoruby/`に置く。取得後にHEADがpinと一致することを確かめる。
- GitHub Actions（`.github/workflows/pages.yml`）が main への push 時と毎日06:00 JST にビルドし、artifact を GitHub Pages へデプロイする。pull request ではビルドだけを走らせる。生成物は commit しない。
- ビルド時に GitHub API で org の public repo 概要を取得して静的に埋め込む。草は org に contribution calendar がないため、org 配下 repo の直近1年の全 commit を JST の日付で集計して SVG を自前生成し、ページに直接埋め込む。
- API の取得に失敗したらビルドを止める。デプロイされないので、前回のサイトがそのまま表示され続ける。
- 不変部分（屋号説明、草、リンク等）は`templates/index.html`が持ち、`{{APP}}`等のプレースホルダへ生成部分を差し替える。
- ページは`index.html`1枚。直近30日のうち新しい5件のニュース、直近1年のポートフォリオ、最近更新したrepo10件をビルド時のHTMLに出す。
- 「以前のニュース」「過去の作品」の全件は`__FUNICULAR_STATE__`のJSONにだけ持ち、DOMには出さない。開閉ボタンを押すとFunicularのcomponentが描画し、種別フィルタで絞れる。閉じるとDOMから外す。

## timeline.jsonl の書き方

1行に1つの JSON。キー:

- `date`（必須）: `YYYY-MM-DD`
- `type`（必須）: `登壇` / `掲載` / `公開` / `お知らせ` / `更新`
- `title`（必須）: 一行の説明
- `url`（任意）: 主リンク
- `links`（任意）: `[{"label":"資料","url":"..."}]` の配列
- `portfolio`（任意）: `true` でポートフォリオ section に抽出
- `note`（任意）: 一言

粒度: 1出来事1行、月数件程度。登壇はイベント日で1件にし、`url`に登壇の日記、`links`に登壇資料だけを置く。プレスリリースは登壇の行に入れず、`掲載`の行にする。掲載はまとめて1件。

## ローカルビルド

`gh auth login`済みの環境で:

```sh
bundle install
ruby build.rb
bundle exec ruby -run -e httpd dist -p 8000
```

http://127.0.0.1:8000/ を開く。`file://`で開くとhydrateせず、ビルド時のHTMLだけが表示される。

## 検査

```sh
bundle exec ruby test/hydration_check.rb
ruby test/check_timeline.rb
```

- `test/hydration_check.rb`: `dist/`をheadless Chromeで開き、hydrateがビルド時のDOMを使い回すこと、ブラウザでの描画がビルド時のHTMLと一致すること、consoleに何も出ないこと、「以前のニュース」を開く・種別で絞る・閉じるが動くことを確かめる。GitHub Actionsでもビルドの後に走る。Chromeの場所は`CHROME`で変えられる。
- `test/check_timeline.rb`: `timeline.jsonl`の全リンクが開けること、記事を主リンクにした行のrepoリンクが記事内で言及されていることを確かめる。`timeline.jsonl`を編集したら走らせる。

## Pages 設定

repo の Settings → Pages → Build and deployment → Source を「GitHub Actions」にする。
