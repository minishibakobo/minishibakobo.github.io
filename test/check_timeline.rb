#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "net/http"
require "uri"

def fetch(url, limit = 5)
  uri = URI(url)
  res = Net::HTTP.get_response(uri, { "User-Agent" => "Mozilla/5.0" })
  return fetch(URI.join(url, res["location"]).to_s, limit - 1) if res.is_a?(Net::HTTPRedirection) && limit.positive?

  res
end

failures = []
File.foreach(File.join(__dir__, "..", "timeline.jsonl"), encoding: "UTF-8").with_index(1) do |line, lineno|
  next if line.strip.empty?

  entry = JSON.parse(line)
  links = Array(entry["links"])
  urls = [entry["url"], *links.map { |l| l["url"] }].compact
  pages = urls.to_h do |url|
    res = fetch(url)
    failures << "timeline.jsonl:#{lineno}: #{url}: HTTP #{res.code}" unless res.is_a?(Net::HTTPSuccess)
    [url, res.body.to_s.force_encoding("UTF-8")]
  end

  article = entry["url"]
  next unless article && !article.start_with?("https://github.com/", "https://speakerdeck.com/", "https://prtimes.jp/")

  links.each do |link|
    repo = link["url"][%r{\Ahttps://github\.com/minishibakobo/([^/]+)\z}, 1]
    next unless repo
    next if pages[article].include?(repo)

    failures << "timeline.jsonl:#{lineno}: #{repo} is not mentioned in #{article}"
  end
end

puts failures
abort "#{failures.size} problem(s)" unless failures.empty?
puts "ok"
