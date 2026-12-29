# Item BQ (docs/spinel-feedback.md): a method answers the lazy enumerator of
# an Array. CRuby prints ["1"]; Spinel 2026.12.26.20500 refuses the program,
# "unsupported a lazy chain held in an instance, class or global variable or
# a constant" (2026-12-28, Linux x86_64).
class List
  def to_a = [1, 2, 3]
  def each_lazily = to_a.lazy
end

puts List.new.each_lazily.map { |x| x.to_s }.first(1).inspect
