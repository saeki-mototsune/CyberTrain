# Item BX (docs/spinel-feedback.md): attr_accessor with the splat of a frozen
# list of Symbols. CRuby prints 1. Spinel 2026.12.26.20500 refused the line in a
# form object of an application (2026-12-29, Linux x86_64); this reduced program
# has been run under CRuby alone.
class Form
  KEYS = %i[a b].freeze
  attr_accessor(*KEYS)
end

form = Form.new
form.a = 1
puts form.a
