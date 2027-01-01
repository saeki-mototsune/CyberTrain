# Item BW (docs/spinel-feedback.md): `raise SomeError, object`, where no
# `SomeError.new(object)` gives the parameter of initialize the object's type.
# CRuby prints "Form is invalid". In the framework Spinel 2026.12.26.20500 took
# no form object there until a method had the `new` (2026-12-29, Linux x86_64);
# this reduced program has been run under CRuby alone.
class Row
  def title = "Row"
end

class Form
  def title = "Form"
end

class Invalid < StandardError
  def initialize(thing)
    super("#{thing.title} is invalid")
  end
end

Invalid.new(Row.new)
begin
  raise Invalid, Form.new
rescue Invalid => e
  puts e.message
end
