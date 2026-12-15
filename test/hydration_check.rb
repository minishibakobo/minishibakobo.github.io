#!/usr/bin/env ruby
# frozen_string_literal: true

require "json"
require "open3"
require "tmpdir"
require "cgi"
require "webrick"
require_relative "../vendor/funicular/lib/funicular"

ROOT = File.expand_path("..", __dir__)
DIST = File.join(ROOT, "dist")
CHROME = ENV.fetch("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
PAGES = {
  "/" => ["index.html", "HomePage"]
}.freeze
FILTER_TYPE = "登壇"

PROBE_BEFORE = <<~HTML
  <script>window.__ssrRoot = document.getElementById("app").firstElementChild;</script>
HTML

PROBE_AFTER = <<~HTML
  <script type="text/ruby">
    component = Funicular.router.current_component
    out = JS.document.createElement("pre")
    out.setAttribute("id", "hydration-check")
    out.setAttribute("data-component", component.class.to_s)
    out.setAttribute("data-same-node", JS.global[:__ssrRoot].isSameNode(component.dom_element).to_s)
    out[:textContent] = Funicular::VDOM::HTMLSerializer.serialize(component.vdom, component.runtime)
    dom = JS.document.createElement("pre")
    dom.setAttribute("id", "dom-check")
    dom[:textContent] = JS.document.getElementById("app")[:innerHTML]
    JS.document.body.appendChild(out)
    JS.document.body.appendChild(dom)
  </script>
HTML

# hydrate後に「以前のニュース」を開き、種別で絞り、閉じる。各段階のDOMを記録する。
INTERACTION_PROBE = <<~HTML
  <script>
  (async () => {
    const wait = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
    const until = async (test) => {
      for (let i = 0; i < 200; i++) { if (test()) return true; await wait(50); }
      return false;
    };
    if (!(await until(() => document.getElementById("hydration-check")))) return;
    const toggle = () => document.querySelector("#news button.toggle");
    const count = () => document.querySelectorAll("#archive li").length;
    const result = { closed: !document.getElementById("archive") };
    toggle().click();
    await until(() => document.getElementById("archive"));
    result.expanded = toggle().getAttribute("aria-expanded");
    result.all = count();
    const filter = [...document.querySelectorAll("#archive .filter button")]
      .find((button) => button.textContent === #{FILTER_TYPE.to_json});
    if (filter) filter.click();
    await wait(200);
    result.filtered = count();
    result.pressed = [...document.querySelectorAll("#archive .filter button[aria-pressed=true]")]
      .map((button) => button.textContent);
    result.types = [...document.querySelectorAll("#archive li .type")].map((span) => span.textContent);
    toggle().click();
    await wait(200);
    result.reclosed = !document.getElementById("archive");
    result.collapsed = toggle().getAttribute("aria-expanded");
    const out = document.createElement("pre");
    out.id = "interaction-check";
    out.textContent = JSON.stringify(result);
    document.body.appendChild(out);
  })();
  </script>
HTML

def page_with_probes(html)
  html.sub("<script>window.__FUNICULAR_STATE__", "#{PROBE_BEFORE}<script>window.__FUNICULAR_STATE__")
      .sub(%(<script src="picoruby/init.iife.js">),
           %(#{PROBE_AFTER}#{INTERACTION_PROBE}<script src="picoruby/init.iife.js">))
end

def check_interaction(dom, state)
  raw = dom[%r{<pre id="interaction-check">(.*?)</pre>}m, 1]
  return ["interaction probe did not finish"] if raw.nil?

  result = JSON.parse(CGI.unescapeHTML(raw))
  archive = state.fetch("archive")
  expected = {
    "closed" => true, "expanded" => "true", "all" => archive.size,
    "filtered" => archive.count { |entry| entry["type"] == FILTER_TYPE }, "pressed" => [FILTER_TYPE],
    "reclosed" => true, "collapsed" => "false"
  }
  problems = expected.filter_map do |key, value|
    "interaction #{key}: expected #{value.inspect}, got #{result[key].inspect}" unless result[key] == value
  end
  problems << "interaction: filter left other types #{result['types'].uniq.inspect}" unless result["types"].uniq == [FILTER_TYPE]
  problems
end

server = WEBrick::HTTPServer.new(BindAddress: "127.0.0.1", Port: 0, DocumentRoot: DIST,
                                  Logger: WEBrick::Log.new(File::NULL), AccessLog: [])
PAGES.each do |path, (file, _)|
  server.mount_proc(path) do |_req, res|
    res["Content-Type"] = "text/html; charset=utf-8"
    res.body = page_with_probes(File.read(File.join(DIST, file), encoding: "UTF-8"))
  end
end
server.mount("/picoruby", WEBrick::HTTPServlet::FileHandler, File.join(DIST, "picoruby"))
server.mount("/funicular", WEBrick::HTTPServlet::FileHandler, File.join(DIST, "funicular"))
server.mount("/style.css", WEBrick::HTTPServlet::FileHandler, File.join(DIST, "style.css"))
server.mount("/icon.png", WEBrick::HTTPServlet::FileHandler, File.join(DIST, "icon.png"))
Thread.new { server.start }
port = server.config[:Port]

failures = []
PAGES.each do |path, (file, component)|
  html = File.read(File.join(DIST, file), encoding: "UTF-8")
  state = JSON.parse(html[/window\.__FUNICULAR_STATE__ = (.*?);<\/script>/, 1])
  ssr = Funicular::SSR.render(path: path, state: state, source_dir: File.join(ROOT, "funicular"))[:html]
  failures << "#{path}: dist HTML does not contain the SSR markup" unless html.include?(%(<div id="app">#{ssr}</div>))

  dom, log, = Dir.mktmpdir do |profile|
    Open3.capture3(CHROME, "--headless=new", "--no-sandbox", "--disable-gpu", "--no-first-run", "--user-data-dir=#{profile}",
                   "--enable-logging=stderr", "--v=0", "--virtual-time-budget=30000",
                   "--dump-dom", "http://127.0.0.1:#{port}#{path}")
  end
  console = log.lines.grep(/CONSOLE|Uncaught|Exception|\[Funicular\]/)
  failures.concat(console.map { |line| "#{path}: console: #{line.strip}" })

  check = dom[%r{<pre id="hydration-check"[^>]*>.*?</pre>}m]
  if check.nil?
    failures << "#{path}: Funicular did not hydrate (no probe output)"
    next
  end
  client = CGI.unescapeHTML(check[%r{>(.*)</pre>}m, 1])
  hydrated = check[/data-component="([^"]*)"/, 1]
  failures << "#{path}: hydrated #{hydrated}, expected #{component}" unless hydrated == component
  failures << "#{path}: server DOM was replaced instead of reused" unless check.include?(%(data-same-node="true"))
  unless client == ssr
    at = (0...[client.size, ssr.size].min).find { |i| client[i] != ssr[i] } || [client.size, ssr.size].min
    failures << "#{path}: client render differs from SSR at #{at}: " \
                "ssr=#{ssr[[at - 40, 0].max, 120].inspect} client=#{client[[at - 40, 0].max, 120].inspect}"
  end
  live = CGI.unescapeHTML(dom[%r{<pre id="dom-check">(.*?)</pre>}m, 1].to_s)
  failures << "#{path}: live DOM differs from SSR" unless live == ssr
failures.concat(check_interaction(dom, state).map { |problem| "#{path}: #{problem}" })
  puts "#{path}: vdom #{client == ssr ? 'match' : 'DIFF'}, dom #{live == ssr ? 'match' : 'DIFF'} (#{ssr.bytesize} bytes)"
end

server.shutdown
puts failures
abort "#{failures.size} problem(s)" unless failures.empty?
puts "ok"
