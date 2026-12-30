# Item BY (docs/spinel-feedback.md): a superclass that a call answers, as
# `class CreatePosts < ActiveRecord::Migration[7.1]` has it. CRuby prints
# "Base". Spinel 2026.12.26.20500 refused the class line of a migration
# (2026-12-29, Linux x86_64); this reduced program has been run under CRuby alone.
class Base
  def self.[](_version) = self
  def name = "Base"
end

class Post < Base[7.1]
end

puts Post.new.name
