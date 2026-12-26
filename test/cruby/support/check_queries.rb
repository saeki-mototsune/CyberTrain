require "json"

# Runs in an application under the preview (test/cruby/check_loads.rb) and
# answers, for each piece of code of its input ({name => code}), how many
# queries it runs over a few records and over twice as many, as {name =>
# [first, second]}; for a path ("/rooms/1"), those of the request.

$LOAD_PATH.unshift(Dir.pwd)
require "cybertrain"
require "cybertrain/streams"
require "./gen/views"
require "./config/app"
require "./gen/app"
require "./gen/routes"
require "cybertrain/test/client"
Cybertrain::DB.connect(Cybertrain::DB::Adapter.connect_target(Cybertrain.config), size: 1)

# Every SELECT that reaches the database.
module CountQueries
  SEEN = []
  %i[execute execute_models].each do |name|
    define_method(name) do |sql, *given|
      SEEN << sql if sql.match?(/\A\s*SELECT/i)
      super(sql, *given)
    end
  end
end
ObjectSpace.each_object(Class).select { |c| c.instance_methods(false).include?(:execute_models) }
           .each { |c| c.prepend(CountQueries) }

class ApplicationController
  def resume_session
    @current_session = nil
    @current_user = User.find(1)
    nil
  end
end

Cybertrain::Application.configure_views(Cybertrain.config, Gen::Views::SOURCES, Gen::Routes.url_resolver)
CLIENT = Cybertrain::Test::Client.new(
  Cybertrain::Application.new(router: Gen::Routes.build(Cybertrain::Router.new), url_resolver: Gen::Routes.url_resolver)
)

def seed(from)
  users = (from...from + 8).map do |i|
    user = User.new(name: "User #{i}", email_address: "u#{i}@example.com", role: i.zero? ? :administrator : :member)
    user.password = "password1"
    user.save!
    Webhook.create!(user_id: user.id, url: "https://example.com/#{i}")
    user
  end
  users.each_with_index do |user, i|
    room = Room.create!(name: "room #{from + i}", kind: "open")
    [[room.id, user.id], [room.id, 1], [1, user.id]].uniq.each do |at, one|
      Membership.create!(room_id: at, user_id: one) if Membership.find_by(room_id: at, user_id: one).nil?
    end
    message = Message.create!(room_id: 1, user_id: user.id, body: "hello")
    Boost.create!(message_id: message.id, user_id: user.id, content: "yes")
  end
end

def queries(code)
  CountQueries::SEEN.clear
  if code.start_with?("/")
    response = CLIENT.get(code, { "Host" => "localhost" })
    raise "#{code}: #{response.status} #{response.body[0, 2000]}" unless response.status == 200
  else
    eval(code)
  end
  CountQueries::SEEN.size
end

asked = JSON.parse($stdin.read)
Dir["lib/probe*.rb"].each { |file| load File.join(Dir.pwd, file) }
seed(0)
first = asked.transform_values { |code| queries(code) }
seed(8)
puts JSON.generate(asked.to_h { |name, code| [name, [first[name], queries(code)]] })
