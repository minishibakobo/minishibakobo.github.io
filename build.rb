#!/usr/bin/env ruby
# frozen_string_literal: true

# 微芝工房サイトのビルド。
# timeline.jsonl（1行1 entry）を読み、dist/index.html と dist/archive.html を生成する。
# GitHub の public repo 概要と草SVGはビルド時に取得し、静的に埋め込む。
# 取得に失敗してもビルドは止めない（該当 section を省く）。

require "json"
require "date"
require "net/http"
require "uri"
require "fileutils"
require "cgi"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path(__dir__)
DIST = File.join(ROOT, "dist")
ORG = "minishibakobo"
USER = "bash0C7"
TYPES = %w[登壇 掲載 公開 お知らせ 更新].freeze
TIMELINE_LIMIT = 20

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
      entry["_date"] = Date.parse(entry["date"])
    rescue Date::Error
      abort "timeline.jsonl:#{lineno}: bad date #{entry['date'].inspect}"
    end
    entries << entry
  end
  entries.sort_by { |e| e["_date"] }.reverse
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
  return nil unless res.is_a?(Net::HTTPSuccess)

  JSON.parse(res.body)
rescue StandardError => e
  warn "fetch failed: #{url}: #{e.class}: #{e.message}"
  nil
end

def fetch_repos
  repos = fetch_json("https://api.github.com/orgs/#{ORG}/repos?sort=pushed&direction=desc&per_page=100")
  return [] unless repos.is_a?(Array)

  repos.reject { |r| r["name"] == "#{ORG}.github.io" || r["fork"] || r["archived"] }
end

# org には contribution calendar がないため、org 配下 repo の commit を
# 日付ごとに集計して草SVGを自前生成する。直近1年、repo ごとに最大300 commit。
def org_grass_svg(repos)
  return nil if repos.empty?

  since = (Date.today - 364).iso8601
  counts = Hash.new(0)
  repos.each do |repo|
    next if repo["pushed_at"].to_s[0, 10] < since

    3.times do |page|
      commits = fetch_json(
        "https://api.github.com/repos/#{ORG}/#{repo['name']}/commits" \
        "?since=#{since}T00:00:00Z&per_page=100&page=#{page + 1}"
      )
      break unless commits.is_a?(Array) && !commits.empty?

      commits.each do |commit|
        date = commit.dig("commit", "committer", "date").to_s[0, 10]
        counts[date] += 1 unless date.empty?
      end
      break if commits.size < 100
    end
  end
  return nil if counts.empty?

  colors = %w[#e3e8dc #b7d8ae #7cb872 #3f7d3a #26551f]
  cell = 10
  gap = 3
  start = Date.today - 364
  start -= start.wday
  weeks = ((Date.today - start) / 7).ceil + 1
  rects = []
  (start..Date.today).each do |date|
    week = (date - start).to_i / 7
    x = week * (cell + gap)
    y = date.wday * (cell + gap)
    count = counts[date.iso8601]
    level = count.zero? ? 0 : [1 + Math.log2(count).floor, 4].min
    rects << %(<rect x="#{x}" y="#{y}" width="#{cell}" height="#{cell}" rx="2" ) +
             %(fill="#{colors[level]}"><title>#{date}: #{count} commits</title></rect>)
  end
  width = weeks * (cell + gap)
  height = 7 * (cell + gap)
  %(<svg xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" ) +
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
  pushed = repo["pushed_at"].to_s[0, 10]
  meta = [repo["language"], ("★#{repo['stargazers_count']}" if repo["stargazers_count"].to_i.positive?)].compact.join(" / ")
  desc = repo["description"] ? " — #{esc(repo['description'])}" : ""
  meta_html = meta.empty? ? "" : %( <span class="note">(#{esc(meta)})</span>)
  %(<li><time datetime="#{esc(pushed)}">#{esc(pushed)}</time> ) +
    %(<a href="#{esc(repo['html_url'])}">#{esc(repo['name'])}</a>#{desc}#{meta_html}</li>)
end

entries = load_timeline
repos = fetch_repos
grass = org_grass_svg(repos)

FileUtils.rm_rf(DIST)
FileUtils.mkdir_p(DIST)
FileUtils.cp(File.join(ROOT, "style.css"), File.join(DIST, "style.css"))
icon = File.join(ROOT, "icon.png")
FileUtils.cp(icon, File.join(DIST, "icon.png")) if File.exist?(icon)
File.write(File.join(DIST, "grass.svg"), grass) if grass

timeline_html = "<ul>\n#{entries.first(TIMELINE_LIMIT).map { |e| entry_html(e) }.join("\n")}\n</ul>"

portfolio = entries.select { |e| e["portfolio"] }
portfolio_html = TYPES.filter_map do |type|
  items = portfolio.select { |e| e["type"] == type }
  next if items.empty?

  "<h3>#{esc(type)}</h3>\n<ul>\n#{items.map { |e| entry_html(e) }.join("\n")}\n</ul>"
end.join("\n")
portfolio_html = "<p>準備中です。</p>" if portfolio_html.empty?

repos_html = if repos.empty?
               %(<p><a href="https://github.com/#{ORG}">GitHub</a>で見られます。</p>)
             else
               "<ul>\n#{repos.first(10).map { |r| repo_html(r) }.join("\n")}\n</ul>"
             end

grass_html = if grass
               %(<p><a href="https://github.com/#{ORG}"><img class="grass" src="grass.svg" ) +
                 %(alt="#{ORG} の直近1年の commit 活動"></a></p>)
             else
               %(<p><a href="https://github.com/#{ORG}">GitHub</a>で見られます。</p>)
             end

# 不変部分は templates/index.html が持ち、生成部分だけを差し替える。
# ビルドが失敗した場合はデプロイされず、前回のサイトがそのまま表示され続ける。
template = File.read(File.join(ROOT, "templates/index.html"), encoding: "UTF-8")
index_html = template
             .gsub("{{TIMELINE}}") { timeline_html }
             .gsub("{{PORTFOLIO}}") { portfolio_html }
             .gsub("{{REPOS}}") { repos_html }
             .gsub("{{GRASS}}") { grass_html }
File.write(File.join(DIST, "index.html"), index_html)

archive_html = template
               .gsub(%r{<title>.*?</title>}) { "<title>活動アーカイブ | 微芝工房</title>" }
               .gsub("{{TIMELINE}}") { "<ul>\n#{entries.map { |e| entry_html(e) }.join("\n")}\n</ul>" }
               .gsub("{{PORTFOLIO}}") { portfolio_html }
               .gsub("{{REPOS}}") { repos_html }
               .gsub("{{GRASS}}") { grass_html }
File.write(File.join(DIST, "archive.html"), archive_html)

puts "built: #{entries.size} entries, #{repos.size} repos, grass=#{grass ? 'yes' : 'no'}"
