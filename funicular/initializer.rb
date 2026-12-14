Funicular.env = "production"

Funicular.start(nil, container: "app") do |router|
  router.get "/", to: HomePage
  router.get "/index.html", to: HomePage
  router.get "/archive.html", to: NewsArchivePage
  router.get "/works.html", to: WorksPage
end
