# Item BS (docs/spinel-feedback.md): a class's to_json takes the state that
# json gives it and options by name. CRuby calls it for an object in an Array
# and prints ["post","post"]; Spinel 2026.12.26.20500 calls the second alone
# and writes the first's to_s (2026-12-28, Linux x86_64).
require "json"

class Named
  def to_json(state = nil, only: nil) = "\"post\""
  def to_s = "to_s"
end

class Splat
  def to_json(state = nil, **options) = "\"post\""
  def to_s = "to_s"
end

puts JSON.generate([Named.new, Splat.new])
