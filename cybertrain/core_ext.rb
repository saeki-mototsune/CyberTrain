# The methods Active Support adds to Ruby's own classes, for the Ruby code of
# an application (docs/design.md D284-D287). `class Array` is never opened
# (spikes/NOTES.md rule 134): an Array answers Enumerable's and Object's.
# cybertrain/core_ext/inquiry is not here: gen/inquiry.rb requires it, in an
# application that calls `inquiry`.
require "cybertrain/core_ext/delegation"
require "cybertrain/core_ext/object"
require "cybertrain/core_ext/enumerable"
require "cybertrain/core_ext/string"
require "cybertrain/core_ext/hash"
require "cybertrain/core_ext/numeric"
require "cybertrain/core_ext/time"
require "cybertrain/core_ext/to_fs"
require "cybertrain/core_ext/to_query"
require "cybertrain/core_ext/to_sentence"
