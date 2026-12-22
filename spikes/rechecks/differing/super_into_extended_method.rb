# Evidence for docs/spinel-feedback.md BF (NOTES rule 128). Kept until BF is closed.
# A class method that calls `super` into a method of an extended module,
# called on a subclass: the module's method runs for the superclass.
#
#   ruby spikes/rechecks/differing/super_into_extended_method.rb
#   spinel spikes/rechecks/differing/super_into_extended_method.rb -o "$TMPDIR/sem" && "$TMPDIR/sem"
#
# Linux x86_64, Spinel 2026.12.21.20494, CRuby 3.3.6, 2026-12-22.
#   CRuby:    base, again, plain, only again, only plain
#   compiled: base, base, plain,
#             undefined method 'only_again' for an instance of Base,
#             undefined method 'only_plain' for an instance of Plain
# With `def self.create = new` on Base, or no `create` there, the compiled
# program prints CRuby's lines.
module Creates
  def create = new
end

class Base
  extend Creates
  def self.create = super
  def hi = "base"
end

# Extends the module again, as a generated STI subclass would.
class Again < Base
  extend Creates
  def hi = "again"
  def only_again = "only again"
end

class Plain < Base
  def hi = "plain"
  def only_plain = "only plain"
end

puts Base.create.hi
puts Again.create.hi
puts Plain.create.hi
begin
  puts Again.create.only_again
rescue NoMethodError => e
  puts e.message
end
begin
  puts Plain.create.only_plain
rescue NoMethodError => e
  puts e.message
end
