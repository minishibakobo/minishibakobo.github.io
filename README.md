# 微芝工房 / MINISHIBAKOBO

微芝工房のホームページ。https://minishibakobo.github.io/

## 仕組み

- `timeline.jsonl` が活動記録のソース。1行1 entry、追記は1行足すだけ。
- `build.rb`（Ruby、標準ライブラリのみ）が `dist/` に静的サイトを生成する。
- GitHub Actions（`.github/workflows/pages.yml`）が main への push 時と毎日06:00 JST にビルドし、artifact を GitHub Pages へデプロイする。pull request ではビルドだけを走らせる。生成物は commit しない。
- ビルド時に GitHub API で org の public repo 概要を取得して静的に埋め込む。草は org に contribution calendar がないため、org 配下 repo の直近1年の全 commit を JST の日付で集計して SVG を自前生成し、ページに直接埋め込む。
- API の取得に失敗したらビルドを止める。デプロイされないので、前回のサイトがそのまま表示され続ける。
- 不変部分（屋号説明、リンク等）は `templates/index.html` と `templates/archive.html` が持ち、生成部分だけを `{{TIMELINE}}` 等のプレースホルダへ差し替える。タイムラインは最新20件をトップに出し、全件を `archive.html` に出す。

## timeline.jsonl の書き方

1行に1つの JSON。キー:

- `date`（必須）: `YYYY-MM-DD`
- `type`（必須）: `登壇` / `掲載` / `公開` / `お知らせ` / `更新`
- `title`（必須）: 一行の説明
- `url`（任意）: 主リンク
- `links`（任意）: `[{"label":"資料","url":"..."}]` の配列
- `portfolio`（任意）: `true` でポートフォリオ section に抽出
- `note`（任意）: 一言

粒度: 1出来事1行、月数件程度。登壇はイベント日で1件、資料リンクは後から同じ行に足す。掲載はまとめて1件。

## ローカルビルド

```sh
GITHUB_TOKEN=... ruby build.rb
# dist/index.html をブラウザで開く
```

token なしでも動くが、GitHub API の未認証 rate limit（1時間60回）を超えるとビルドが止まる。

## Pages 設定

repo の Settings → Pages → Build and deployment → Source を「GitHub Actions」にする。
