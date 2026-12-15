Funicular.env = "production"

Funicular.start(nil, container: "app") do |router|
  router.get "/", to: HomePage
  router.get "/index.html", to: HomePage
end
