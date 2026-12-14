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
      span(class: "type") { entry["type"] }
      if entry["url"]
        a(href: entry["url"], class: "title") { entry["title"] }
      else
        span(class: "title") { entry["title"] }
      end
      links = entry["links"] || []
      unless links.empty?
        span(class: "links") do
          links.each do |link|
            span { a(href: link["url"]) { link["label"] } }
          end
        end
      end
      span(class: "note") { entry["note"] } if entry["note"]
    end
  end

  def portfolio_sections(entries, empty_message)
    div do
      if entries.empty?
        p { empty_message }
      else
        TYPES.each do |type|
          items = entries.select { |entry| entry["type"] == type }
          next if items.empty?

          h3 { type }
          entry_list(items)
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
end

class HomePage < Funicular::Component
  include SiteView

  def render
    div do
      section(id: "news") do
        h2 { "ニュース" }
        if state[:news].empty?
          p { "直近#{state[:news_days]}日のニュースはありません。" }
        else
          entry_list(state[:news])
        end
        p { a(href: "archive.html") { "以前のニュース" } }
      end
      section(id: "portfolio") do
        h2 { "ポートフォリオ" }
        portfolio_sections(state[:portfolio], "直近1年の作品はありません。")
        p { a(href: "works.html") { "過去の作品" } }
      end
      section(id: "repos") do
        h2 { "最近更新したrepo" }
        ul do
          state[:repos].each { |repo| repo_item(repo) }
        end
      end
    end
  end
end

class NewsArchivePage < Funicular::Component
  include SiteView

  def render
    section(id: "news") do
      h2 { "ニュースアーカイブ" }
      entry_list(state[:entries])
      p { a(href: "./") { "トップへ戻る" } }
    end
  end
end

class WorksPage < Funicular::Component
  include SiteView

  def render
    section(id: "portfolio") do
      h2 { "過去の作品" }
      portfolio_sections(state[:portfolio], "準備中です。")
      p { a(href: "./") { "トップへ戻る" } }
    end
  end
end
