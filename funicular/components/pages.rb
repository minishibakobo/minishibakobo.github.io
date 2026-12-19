module SiteView
  TYPES = %w[登壇 掲載 公開 お知らせ 更新]

  def entry_list(entries)
    ul do
      entries.each { |entry| entry_item(entry) }
    end
  end

  def entry_item(entry)
    li do
      tag(:time, datetime: entry["date"]) { entry["date"] }
      span(class: "body") do
        span(class: "type") { entry["type"] }
        if entry["url"]
          a(href: entry["url"], class: "title") { entry["title"] }
        else
          span(class: "title") { entry["title"] }
        end
        span(class: "note") { entry["note"] } if entry["note"]
      end
      links = entry["links"] || []
      unless links.empty?
        span(class: "links") do
          links.each { |link| a(href: link["url"]) { link["label"] } }
        end
      end
    end
  end

  def portfolio_sections(entries, empty_message)
    div(class: "groups") do
      if entries.empty?
        p { empty_message }
      else
        TYPES.each do |type|
          items = entries.select { |entry| entry["type"] == type }
          next if items.empty?

          div(class: "group") do
            h3 { type }
            entry_list(items)
          end
        end
      end
    end
  end

  def repo_item(repo)
    li do
      tag(:time, datetime: repo["pushed"]) { repo["pushed"] }
      a(href: repo["url"]) { repo["name"] }
      span(class: "desc") { repo["description"] } if repo["description"]
    end
  end

  # 開閉ボタン。閉じている間は中身をDOMに出さない。
  def disclosure_button(label, entries, open_key, type_key)
    opened = state[open_key]
    button(type: "button", class: "toggle", "aria-expanded": opened.to_s,
           onclick: ->(_event) { patch(open_key => !opened, type_key => nil) }) do
      "#{label}（#{entries.size}件）"
    end
  end

  # 種別フィルタ。entriesに出てくる種別だけを並べる。
  def type_filter(entries, type_key)
    current = state[type_key]
    types = TYPES.select { |type| entries.any? { |entry| entry["type"] == type } }
    div(class: "filter") do
      [nil, *types].each do |type|
        button(type: "button", "aria-pressed": (current == type).to_s,
               onclick: ->(_event) { patch(type_key => type) }) { type || "すべて" }
      end
    end
  end

  def filtered(entries, type)
    type ? entries.select { |entry| entry["type"] == type } : entries
  end
end

class HomePage < Funicular::Component
  include SiteView

  def initialize_state
    { archive_open: false, archive_type: nil, works_open: false, works_type: nil }
  end

  def render
    div do
      section(id: "news") do
        h2 { "ニュース" }
        if state[:news].empty?
          p { "直近#{state[:news_days]}日のニュースはありません。" }
        else
          entry_list(state[:news])
        end
        disclosure_button("以前のニュース", state[:archive], :archive_open, :archive_type)
        if state[:archive_open]
          div(id: "archive") do
            type_filter(state[:archive], :archive_type)
            entry_list(filtered(state[:archive], state[:archive_type]))
          end
        end
      end
      section(id: "portfolio") do
        h2 { "ポートフォリオ" }
        portfolio_sections(state[:portfolio], "直近1年の作品はありません。")
        disclosure_button("過去の作品", state[:works], :works_open, :works_type)
        if state[:works_open]
          div(id: "works") do
            type_filter(state[:works], :works_type)
            portfolio_sections(filtered(state[:works], state[:works_type]), "準備中です。")
          end
        end
      end
      section(id: "repos") do
        h2 { "最近更新したリポジトリ" }
        ul do
          state[:repos].each { |repo| repo_item(repo) }
        end
      end
    end
  end
end
