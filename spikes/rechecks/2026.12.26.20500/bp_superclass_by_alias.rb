# Item BP (docs/spinel-feedback.md): a class is opened again with its
# superclass named by another constant. CRuby compares the classes and
# prints "hello"; Spinel 2026.12.26.20500 raises "superclass mismatch for
# class Post (TypeError)" (2026-12-27, Linux x86_64).
class Base
  def hello = "hello"
end

Record = Base

class Post < Base
end

class Post < Record
end

puts Post.new.hello
