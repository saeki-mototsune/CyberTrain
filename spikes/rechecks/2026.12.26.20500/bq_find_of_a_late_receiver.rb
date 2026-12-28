# Item BQ (docs/spinel-feedback.md): a method answers an Array or, from a
# local variable, a copy of its object. `find` of that value is the class's
# own: CRuby prints "found 2"; Spinel 2026.12.26.20500 calls Enumerable's
# and prints an Enumerator (2026-12-28, Linux x86_64).
module Finders
  def each(&blk) = [1, 2].each(&blk)
  def find(id) = "found #{id}"
  def copy = dup

  def some(all)
    return [1, 2] if all

    rel = copy
    rel
  end
end

class List
  include Finders
end

puts List.new.some(false).find(2)
