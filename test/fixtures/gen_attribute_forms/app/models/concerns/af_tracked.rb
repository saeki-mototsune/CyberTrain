module AfTracked
  extend ActiveSupport::Concern

  TRACKED = true
  MARK = "af-"

  included do
    attribute :tracked, :boolean, default: -> { TRACKED }
    normalizes :code, with: ->(code) { canonical_code(code) }
    alias_attribute :reference, :code
    attr_readonly :code
    generates_token_for :tracking, expires_in: 3600 do
      "#{MARK}#{code}"
    end
  end

  class_methods do
    def canonical_code(code) = MARK + code.to_s.delete_prefix(MARK)
  end
end
