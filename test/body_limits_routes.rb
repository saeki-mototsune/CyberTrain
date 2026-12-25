# Config#body_limits against the Router (docs/design.md D261): no spelling of
# a path may bring a request to an action with a higher limit than the action
# is meant to have, where one entry lowers a limit and another raises one.
# Every target built from the pieces below goes through a real Router with a
# literal, a `:name`, a `format: false` and two glob routes; what it reached,
# and with which parameter, says the most its body may be.
require "cybertrain/router"
require "cybertrain/test"
require "spinel-http/body_limits"

DEFAULT = 1_000
SMALL = 100
TINY = 10
LARGE = 50_000

LIMITS = SpinelHttp::BodyLimits.new(DEFAULT, { "/files/" => SMALL, "/files/private" => TINY, "/files/big" => LARGE,
                                               "/webhooks" => SMALL, "/webhooks/upload/" => LARGE })

# The route a request took and its parameter, as "name:value".
def limits_router
  router = Cybertrain::Router.new
  router.post("/files/big") { |c| c.response.body = "big:" }
  router.post("/files/*path") { |c| c.response.body = "name:/files/#{c.route_params["path"]}" }
  router.add("POST", "/webhooks/upload", "upload", false) { |c| c.response.body = "big:" }
  router.post("/webhooks/:provider") { |c| c.response.body = "provider:" }
  router.post("/*rest") { |c| c.response.body = "name:/#{c.route_params["rest"]}" }
  router
end

ROUTER = limits_router

def reached(target)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("POST", target, {}, "", "127.0.0.1"))
  ROUTER.call(ctx)
  ctx.response.body
end

# The limit of the thing a glob's parameter names, by its text alone: written
# out here, not asked of BodyLimits.
def limit_of_name(name)
  path = "#{name}/"
  return TINY if path.start_with?("/files/private/")
  return LARGE if path.start_with?("/files/big/") || path.start_with?("/webhooks/upload/")
  return SMALL if path.start_with?("/files/") || path.start_with?("/webhooks/")

  DEFAULT
end

# The most a request that reached this may send.
def ceiling(answer)
  return LARGE if answer == "big:"
  return SMALL if answer == "provider:"
  return -1 unless answer.start_with?("name:")

  name = answer.byteslice(5, answer.bytesize - 5).to_s
  # an application that reads "a//b" as "a/b" gets no more for it
  plain = "/#{name.split("/").reject(&:empty?).join("/")}"
  [limit_of_name(name), limit_of_name(plain)].min
end

NAMES = ["files", "big", "private", "webhooks", "upload", "x"]
SLASHES = ["/", "%2F", "//", "/%2f"]
ENDS = ["", "/", ".json", ".json/", "%2Ejson", ".a-b", ".", "%2F", "%2F.json", ".#{"e" * 21}"]

def targets
  list = Array.new(0) { "" }
  NAMES.each do |a|
    ENDS.each { |finish| list << "/#{a}#{finish}" }
    SLASHES.each do |s|
      NAMES.each do |b|
        ENDS.each { |finish| list << "/#{a}#{s}#{b}#{finish}" }
        SLASHES.each do |t|
          NAMES.each { |c| ENDS.each { |finish| list << "/#{a}#{s}#{b}#{t}#{c}#{finish}" } }
        end
      end
    end
  end
  list
end

test "no spelling reaches an action with more than the action's limit" do
  escaped = Array.new(0) { "" }
  counts = { "big:" => 0, "provider:" => 0, "name:" => 0 }
  targets.each do |target|
    answer = reached(target)
    counts[answer.byteslice(0, answer.index(":").to_i + 1).to_s] += 1
    limit = LIMITS.body_limit_for(target)
    escaped << "#{target} has #{limit}, reached #{answer}" if limit > ceiling(answer)
  end
  assert_equal "", escaped.first(5).join("\n")
  # every kind of route was reached
  assert counts["big:"] > 10 && counts["provider:"] > 10 && counts["name:"] > 10_000
end

test "a path spelled plainly has exactly its action's limit" do
  ["/files/big", "/files/big/", "/files//big", "/files/%62ig", "/files/big/x", "/files/x", "/files/private/x",
   "/webhooks/upload", "/webhooks/x", "/webhooks/x.json", "/files/private.json", "/x", "/x.json"].each do |target|
    assert_equal "#{target} #{ceiling(reached(target))}", "#{target} #{LIMITS.body_limit_for(target)}"
  end
end

test "the spellings a raised limit does not follow" do
  # the catch-all's, not /files/big's
  assert_equal "name:/files/big.a-b", reached("/files/big.a-b")
  assert_equal SMALL, LIMITS.body_limit_for("/files/big.a-b")
  # `format: false` leaves this one to :provider
  assert_equal "provider:", reached("/webhooks/upload.json")
  assert_equal SMALL, LIMITS.body_limit_for("/webhooks/upload.json")
  # one parameter for both, so the lower limit for both
  assert_equal reached("/files/private/x"), reached("/files/private%2Fx")
  assert_equal TINY, LIMITS.body_limit_for("/files/private%2Fx")
end

# A route with a parameter after its glob takes one encoded slash as a
# separator and the next as part of the parameter; the raised entry is inside
# the lowered one.
NESTED = SpinelHttp::BodyLimits.new(DEFAULT, { "/files/a/private" => TINY, "/files/a/private/big" => LARGE })

def nested_router
  router = Cybertrain::Router.new
  router.post("/files/*path/:b") { |c| c.response.body = "#{c.route_params["path"]} #{c.route_params["b"]}" }
  router
end

NESTED_ROUTER = nested_router

# The most the action may receive for its two parameters: `b` holding a "/"
# is no folder of `path`.
def nested_ceiling(answer)
  path, b = answer.split(" ")
  path = "#{path}/"
  return DEFAULT unless path.start_with?("a/private/") || (path == "a/" && b == "private")
  return LARGE if path.start_with?("a/private/big/") || (path == "a/private/" && b == "big")

  TINY
end

test "encoded slashes a route reads differently in one path do not leave the lower limit" do
  escaped = Array.new(0) { "" }
  parts = ["a", "private", "big", "x"]
  slashes = ["/", "%2F"]
  routed = 0
  tails = Array.new(0) { "" }
  parts.each { |c| ["", ".json", ".a-b", "%2Fx"].each { |finish| tails << "#{c}#{finish}" } }
  slashes.each do |s|
    parts.each do |a|
      slashes.each do |t|
        parts.each do |b|
          slashes.each do |u|
            tails.each do |tail|
              target = "/files/#{a}#{s}#{b}#{t}#{tail}"
              deeper = "/files/#{a}#{s}#{b}#{t}big#{u}#{tail}"
              [target, deeper].each do |sent|
                ctx = Cybertrain::Context.new(Cybertrain::Request.new("POST", sent, {}, "", "127.0.0.1"))
                NESTED_ROUTER.call(ctx)
                next if ctx.response.status == 404

                routed += 1
                limit = NESTED.body_limit_for(sent)
                reached_with = ctx.response.body
                escaped << "#{sent} has #{limit}, reached #{reached_with}" if limit > nested_ceiling(reached_with)
              end
            end
          end
        end
      end
    end
  end
  assert_equal "", escaped.first(5).join("\n")
  assert routed > 1_000
  assert_equal LARGE, NESTED.body_limit_for("/files/a/private/big/x")
end

Cybertrain::Test.run!
