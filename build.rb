#!/usr/bin/env ruby
# frozen_string_literal: true

# 微芝工房サイトのビルド。
# GitHub の public repo 概要と草SVGはビルド時に取得し、静的に埋め込む。

require "json"
require "date"
require "time"
require "open3"
require "fileutils"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path(__dir__)
DIST = File.join(ROOT, "dist")
FUNICULAR_REPO = "https://github.com/picoruby/funicular.git"
FUNICULAR_SHA = "fe7f88700a201e80269a3e54221770b9ca0025f4"
FUNICULAR_SRC = File.join(ROOT, "vendor", "funicular")
FUNICULAR_DIR = File.join(ROOT, "funicular")
APP_SOURCES = %w[funicular/components/pages.rb funicular/initializer.rb].freeze
ORG = "minishibakobo"
NEWS_DAYS = 30
PORTFOLIO_DAYS = 365
REPOS_LIMIT = 10
JST = "+09:00"

def funicular_git(*args)
  out, status = Open3.capture2("git", "-C", FUNICULAR_SRC, *args)
  abort "git #{args.join(' ')} failed in #{FUNICULAR_SRC}" unless status.success?

  out.strip
end

def funicular_pinned?
  File.exist?(File.join(FUNICULAR_SRC, ".git")) &&
    funicular_git("rev-parse", "HEAD") == FUNICULAR_SHA &&
    funicular_git("status", "--porcelain").empty?
end

def ensure_funicular
  unless funicular_pinned?
    FileUtils.rm_rf(FUNICULAR_SRC)
    FileUtils.mkdir_p(FUNICULAR_SRC)
    funicular_git("init", "-q")
    funicular_git("fetch", "-q", "--depth", "1", FUNICULAR_REPO, FUNICULAR_SHA)
    funicular_git("checkout", "-q", FUNICULAR_SHA)
  end
  abort "vendor/funicular is not at #{FUNICULAR_SHA}" unless funicular_pinned?

  require File.join(FUNICULAR_SRC, "lib", "funicular")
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
    unless SiteView::TYPES.include?(entry["type"])
      abort "timeline.jsonl:#{lineno}: unknown type #{entry['type'].inspect} (allowed: #{SiteView::TYPES.join('/')})"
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

def gh_api(path)
  out, err, status = Open3.capture3("gh", "api", "--paginate", "--slurp", path)
  abort "gh api #{path} failed: #{err.strip}" unless status.success?

  JSON.parse(out).flatten(1)
end

def fetch_repos
  gh_api("orgs/#{ORG}/repos?sort=pushed&direction=desc&per_page=100")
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

    gh_api("repos/#{ORG}/#{repo['name']}/commits?since=#{since.utc.iso8601}&per_page=100").each do |commit|
      date = Time.iso8601(commit.dig("commit", "committer", "date")).getlocal(JST).to_date
      counts[date] += 1
    end
  end

  colors = %w[#e3e8dc #b7d8ae #7cb872 #3f7d3a #26551f]
  cell = 10
  gap = 3
  start = first - first.wday
  weeks = ((today - start).to_i / 7) + 1
  rects = (start..today).map do |date|
    x = ((date - start).to_i / 7) * (cell + gap)
    y = date.wday * (cell + gap)
    count = counts[date]
    level = count.zero? ? 0 : [1 + Math.log2(count).floor, 4].min
    %(<rect x="#{x}" y="#{y}" width="#{cell}" height="#{cell}" rx="2" fill="#{colors[level]}">) +
      %(<title>#{date}: #{count} commits</title></rect>)
  end
  width = weeks * (cell + gap)
  height = 7 * (cell + gap)
  %(<svg class="grass" xmlns="http://www.w3.org/2000/svg" width="#{width}" height="#{height}" ) +
    %(viewBox="0 0 #{width} #{height}" role="img" ) +
    %(aria-label="#{ORG}の直近1年のcommit">#{rects.join}</svg>)
end

def entry_state(entry)
  entry.slice("date", "type", "title", "url", "links", "note")
end

def repo_state(repo)
  {
    "name" => repo["name"],
    "url" => repo["html_url"],
    "pushed" => Time.iso8601(repo["pushed_at"]).getlocal(JST).to_date.iso8601,
    "description" => repo["description"]
  }
end

def scripts_html(state)
  json = JSON.generate(state).gsub("<", "\\u003c")
  [
    %(<script>window.__FUNICULAR_STATE__ = #{json};</script>),
    *APP_SOURCES.map { |path| %(<script type="text/ruby" src="#{path}"></script>) },
    %(<script src="picoruby/init.iife.js"></script>)
  ].join("\n")
end

def write_page(file, template, path, state, parts = {})
  html = Funicular::SSR.render(path: path, state: state, source_dir: FUNICULAR_DIR)[:html]
  abort "no Funicular route for #{path}" if html.empty?

  page = render(template, parts.merge("APP" => html, "SCRIPTS" => scripts_html(state)))
  File.write(File.join(DIST, file), page)
end

def render(name, parts)
  template = File.read(File.join(ROOT, "templates", name), encoding: "UTF-8")
  template.gsub(/\{\{(\w+)\}\}/) { parts.fetch(Regexp.last_match(1)) }
end

ensure_funicular
Funicular::SSR::Runtime.boot!(FUNICULAR_DIR)
entries = load_timeline
repos = fetch_repos
grass = org_grass_svg(repos)

today = today_jst
news = entries.select { |e| e["_date"] > today - NEWS_DAYS }
portfolio = entries.select { |e| e["portfolio"] }
recent_portfolio = portfolio.select { |e| e["_date"] > today - PORTFOLIO_DAYS }

FileUtils.rm_rf(DIST)
FileUtils.mkdir_p(DIST)
FileUtils.cp(File.join(ROOT, "style.css"), File.join(DIST, "style.css"))
FileUtils.cp(File.join(ROOT, "icon.png"), File.join(DIST, "icon.png"))
FileUtils.mkdir_p(File.join(DIST, "picoruby"))
%w[init.iife.js picoruby.js picoruby.wasm].each do |name|
  FileUtils.cp(File.join(Funicular::VENDOR_PICORUBY_DIR, "dist", name), File.join(DIST, "picoruby", name))
end
APP_SOURCES.each do |path|
  FileUtils.mkdir_p(File.dirname(File.join(DIST, path)))
  FileUtils.cp(File.join(ROOT, path), File.join(DIST, path))
end

write_page("index.html", "index.html", "/", {
  "news" => news.map { |e| entry_state(e) },
  "news_days" => NEWS_DAYS,
  "portfolio" => recent_portfolio.map { |e| entry_state(e) },
  "repos" => repos.first(REPOS_LIMIT).map { |r| repo_state(r) }
}, { "ACTIVITY" => %(<p><a href="https://github.com/#{ORG}">#{grass}</a></p>) })
write_page("archive.html", "list.html", "/archive.html", {
  "entries" => entries.map { |e| entry_state(e) }
}, { "TITLE" => "ニュースアーカイブ" })
write_page("works.html", "list.html", "/works.html", {
  "portfolio" => portfolio.map { |e| entry_state(e) }
}, { "TITLE" => "過去の作品" })

puts "built: #{entries.size} entries, #{repos.size} repos, #{grass.scan('<rect').size} grass cells, " \
     "funicular #{Funicular::VERSION}, picoruby.wasm #{Funicular.vendored_wasm_version}"
