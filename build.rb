#!/usr/bin/env ruby
# frozen_string_literal: true

# 微芝工房サイトのビルド。
# timeline.jsonl（1行1 entry）を読み、dist/index.html と dist/archive.html を生成する。
# GitHub の public repo 概要と草SVGはビルド時に取得し、静的に埋め込む。

require "json"
require "date"
require "time"
require "net/http"
require "uri"
require "fileutils"
require "cgi"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path(__dir__)
DIST = File.join(ROOT, "dist")
ORG = "minishibakobo"
TYPES = %w[登壇 掲載 公開 お知らせ 更新].freeze
TIMELINE_LIMIT = 20
JST = "+09:00"

def esc(text)
  CGI.escapeHTML(text.to_s)
end

def load_timeline
  path = File.join(ROOT, "timeline.jsonl")
  entries = []
  File.foreach(path, encoding: "UTF-8").with_index(1) do |line, lineno|
    line = line.strip
    next if line.empty?

    begin
      entry = JSON.parse(line)
    rescue JSON::ParserError => e
      abort "timeline.jsonl:#{lineno}: JSON parse error: #{e.message}"
    end
    %w[date type title].each do |key|
      abort "timeline.jsonl:#{lineno}: missing #{key}" if entry[key].to_s.empty?
    end
    unless TYPES.include?(entry["type"])
      abort "timeline.jsonl:#{lineno}: unknown type #{entry['type'].inspect} (allowed: #{TYPES.join('/')})"
    end
    begin
      entry["_date"] = Date.iso8601(entry["date"].to_s)
    rescue Date::Error
      abort "timeline.jsonl:#{lineno}: bad date #{entry['date'].inspect} (YYYY-MM-DD)"
    end
    entries << entry
  end
  entries.each_with_index.sort_by { |e, i| [-e["_date"].jd, i] }.map(&:first)
end

def fetch_json(url)
  uri = URI(url)
  req = Net::HTTP::Get.new(uri)
  req["Accept"] = "application/vnd.github+json"
  req["User-Agent"] = "minishibakobo-site-build"
  token = ENV["GITHUB_TOKEN"]
  req["Authorization"] = "Bearer #{token}" if token && !token.empty?
  res = Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 10, read_timeout: 20) do |http|
    http.request(req)
  end
  abort "fetch failed: #{url}: HTTP #{res.code} #{res.body.to_s[0, 200]}" unless res.is_a?(Net::HTTPSuccess)

  JSON.parse(res.body)
end

def fetch_repos
  fetch_json("https://api.github.com/orgs/#{ORG}/repos?sort=pushed&direction=desc&per_page=100")
    .reject { |r| r["name"] == "#{ORG}.github.io" || r["fork"] || r["archived"] }
end

def today_jst
  Time.now.getlocal(JST).to_date
end

def org_grass_svg(repos)
  today = today_jst
  first = today - 364
  since = Time.new(first.year, first.month, first.day, 0, 0, 0, JST)
  counts = Hash.new(0)
  repos.each do |repo|
    next if Time.iso8601(repo["pushed_at"]) < since

    page = 1
    loop do
      commits = fetch_json(
        "https://api.github.com/repos/#{ORG}/#{repo['name']}/commits" \
        "?since=#{since.utc.iso8601}&per_page=100&page=#{page}"
      )
      commits.each do |commit|
        date = Time.iso8601(commit.dig("commit", "committer", "date")).getlocal(JST).to_date
        counts[date] += 1
      end
      break if commits.size < 100

      page += 1
    end
  end

  cell = 10
  gap = 3
  start = first - first.wday
  weeks = ((today - start).to_i / 7) + 1
  rects = (start..today).map do |date|
    x = ((date - start).to_i / 7) * (cell + gap)
    y = date.wday * (cell + gap)
    count = counts[date]
    level = count.zero? ? 0 : [1 + Math.log2(count).floor, 4].min
    %(<rect x="#{x}" y="#{y}" width="#{cell}" height="#{cell}" rx="2" class="g#{level}">) +
      %(<title>#{date}: #{count} commits</title></rect>)
  end
  width = weeks * (cell + gap)
  height = 7 * (cell + gap)
  %(<svg class="grass" xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" ) +
    %(viewBox="0 0 #{width} #{height}" role="img" ) +
    %(aria-label="#{ORG} の直近1年の commit 活動">#{rects.join}</svg>)
end

def entry_html(entry)
  title = esc(entry["title"])
  title = %(<a href="#{esc(entry['url'])}">#{title}</a>) if entry["url"]
  links = Array(entry["links"]).map do |link|
    %(<a href="#{esc(link['url'])}">#{esc(link['label'])}</a>)
  end
  note = entry["note"] ? %( <span class="note">#{esc(entry['note'])}</span>) : ""
  links_html = links.empty? ? "" : %( <span class="links">[#{links.join(' / ')}]</span>)
  %(<li><time datetime="#{esc(entry['date'])}">#{esc(entry['date'])}</time> ) +
    %(<span class="type">#{esc(entry['type'])}</span> #{title}#{links_html}#{note}</li>)
end

def repo_html(repo)
  pushed = Time.iso8601(repo["pushed_at"]).getlocal(JST).to_date.iso8601
  meta = [repo["language"], ("★#{repo['stargazers_count']}" if repo["stargazers_count"].to_i.positive?)].compact.join(" / ")
  desc = repo["description"] ? " — #{esc(repo['description'])}" : ""
  meta_html = meta.empty? ? "" : %( <span class="note">(#{esc(meta)})</span>)
  %(<li><time datetime="#{esc(pushed)}">#{esc(pushed)}</time> ) +
    %(<a href="#{esc(repo['html_url'])}">#{esc(repo['name'])}</a>#{desc}#{meta_html}</li>)
end

def list_html(entries)
  "<ul>\n#{entries.map { |e| entry_html(e) }.join("\n")}\n</ul>"
end

def render(name, parts)
  template = File.read(File.join(ROOT, "templates", name), encoding: "UTF-8")
  template.gsub(/\{\{(\w+)\}\}/) { parts.fetch(Regexp.last_match(1)) }
end

entries = load_timeline
repos = fetch_repos
grass = org_grass_svg(repos)

timeline_html = list_html(entries.first(TIMELINE_LIMIT))
timeline_html += %(\n<p><a href="archive.html">以前の活動</a></p>) if entries.size > TIMELINE_LIMIT

portfolio = entries.select { |e| e["portfolio"] }
portfolio_html = TYPES.filter_map do |type|
  items = portfolio.select { |e| e["type"] == type }
  next if items.empty?

  "<h3>#{esc(type)}</h3>\n#{list_html(items)}"
end.join("\n")
portfolio_html = "<p>準備中です。</p>" if portfolio_html.empty?

repos_html = "<ul>\n#{repos.first(10).map { |r| repo_html(r) }.join("\n")}\n</ul>"
grass_html = %(<p><a href="https://github.com/#{ORG}">#{grass}</a></p>)

FileUtils.rm_rf(DIST)
FileUtils.mkdir_p(DIST)
FileUtils.cp(File.join(ROOT, "style.css"), File.join(DIST, "style.css"))
FileUtils.cp(File.join(ROOT, "icon.png"), File.join(DIST, "icon.png"))
File.write(File.join(DIST, "index.html"), render("index.html", {
  "TIMELINE" => timeline_html,
  "PORTFOLIO" => portfolio_html,
  "REPOS" => repos_html,
  "GRASS" => grass_html
}))
File.write(File.join(DIST, "archive.html"), render("archive.html", { "TIMELINE" => list_html(entries) }))

puts "built: #{entries.size} entries, #{repos.size} repos, #{grass.scan('<rect').size} grass cells"
