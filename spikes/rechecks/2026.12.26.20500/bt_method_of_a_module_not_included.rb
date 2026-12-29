# Item BT (docs/spinel-feedback.md): a method of a module, called on what
# a method of the module gives for an object of a class that does not
# include it. CRuby prints ["b"] and "no such method"; Spinel
# 2026.12.26.20500 writes C that does not compile (2026-12-28, Linux
# x86_64).
module Listed
  def where(name)
    rel = copy
    rel.name = name
    rel
  end

  def copy = dup

  def list
    out = empty
    out << name
    out
  end
end

class Base
  def initialize(name) = @name = name
  attr_accessor :name
  def names(other) = Base.new(other).where("x").list
end

class Kid < Base
  include Listed
  def empty = Array.new(0) { "" }
end

puts Kid.new("a").where("b").list.inspect
begin
  puts Kid.new("a").names("k").inspect
rescue NoMethodError
  puts "no such method"
end
