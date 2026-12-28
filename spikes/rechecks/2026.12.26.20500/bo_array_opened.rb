# Item BO (docs/spinel-feedback.md): in a program that opens `class Array`,
# an object of an Array that a module's instance variable holds loses its
# class. CRuby prints "a"; Spinel 2026.12.26.20500 raises "undefined method
# 'name' for an instance of Item (NoMethodError)". Without the `class Array`
# lines, or with `class Hash`, it prints "a" too (2026-12-27, Linux x86_64).
class Item
  attr_reader :name

  def initialize(name)
    @name = name
  end
end

module Registry
  @items = Array.new(1) { Item.new("a") }

  def self.show
    puts @items[0].name
  end
end

class Array
  def second_last = self[-2]
end

Registry.show
