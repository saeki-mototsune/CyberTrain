require "json"

# Runs in an application under the preview (test/cruby/check_unfollowed.rb),
# and says which of the things it is given raise, as {name => message}, nil
# for one that does not. Reads {"run": [[name, file or nil, code], ...],
# "get": [paths]} from its input: a file is loaded before its code runs.

$LOAD_PATH.unshift(Dir.pwd)
require "cybertrain"
require "cybertrain/streams"
require "./gen/views"
require "./config/app"
require "./gen/app"
require "./gen/routes"
require "cybertrain/test/client"
Cybertrain::DB.connect(Cybertrain::DB::Adapter.connect_target(Cybertrain.config), size: 1)

def seed
  %w[One Two].each do |title|
    article = Article.create!(title: title, body: "some words, and more")
    article.comments.create!(commenter: "Ann", body: "hello")
  end
end

def outcome
  yield
  nil
rescue StandardError, NotImplementedError => e
  "#{e.class}: #{e.message.lines.first.to_s.strip}"
end

input = JSON.parse($stdin.read)
found = input.fetch("run").to_h do |name, file, code|
  said = nil
  Cybertrain::Model.transaction do
    seed
    said = outcome do
      load File.join(Dir.pwd, file) if file
      eval(code)
    end
    raise Cybertrain::DB::Rollback
  end
  [name, said]
end

seed
Cybertrain::Application.configure_views(Cybertrain.config, Gen::Views::SOURCES, Gen::Routes.url_resolver)
client = Cybertrain::Test::Client.new(
  Cybertrain::Application.new(router: Gen::Routes.build(Cybertrain::Router.new), url_resolver: Gen::Routes.url_resolver)
)
input.fetch("get").each do |path|
  response = client.get(path, { "Host" => "localhost" })
  found[path] = response.status == 200 ? nil : response.body.gsub(/<[^>]*>/, " ").squeeze(" \n")[0, 300]
end
puts JSON.generate(found)
