# The methods Active Support adds to Ruby's own classes, for the Ruby code of
# an application (docs/design.md D285). `class Array` is never opened
# (spikes/NOTES.md rule 134): an Array answers Enumerable's and Object's.
require "cybertrain/core_ext/object"
require "cybertrain/core_ext/enumerable"
