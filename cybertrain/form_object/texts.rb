require "cybertrain/i18n"

# The names and messages of form objects, whose texts are under `activemodel`
# and not `activerecord`: what cybertrain/i18n.rb asks of a model, answered for
# both. Loaded with cybertrain/form_object, so that a program without form
# objects has none of it.
module I18n
  # The key of each form object's class ("form/import"), with those of the
  # classes above it after its own. Filled as gen/forms loads.
  FORM_KEYS__i18n = { "\u0000" => [""] }

  # @api private
  def self.add_form__i18n(keys)
    FORM_KEYS__i18n[keys[0]] = keys
    nil
  end

  # @api private
  def self.model_attribute_text(mk, a)
    form_keys = FORM_KEYS__i18n[mk]
    return I18n.find_translation("activerecord.attributes.#{mk}.#{a}") if form_keys.nil?

    form_keys.each do |key|
      found = I18n.find_translation("activemodel.attributes.#{key}.#{a}")
      return found unless found.nil?
    end
    I18n.find_translation("attributes.#{a}")
  end

  # @api private
  def self.model_name_text(mk)
    form_keys = FORM_KEYS__i18n[mk]
    return I18n.find_translation("activerecord.models.#{mk}", { count: 1 }) if form_keys.nil?

    form_keys.each do |key|
      found = I18n.find_translation("activemodel.models.#{key}", { count: 1 })
      return found unless found.nil?
    end
    nil
  end

  # @api private
  def self.model_error_keys(mk, a, ty)
    keys = Array.new(0) { "" }
    form_keys = FORM_KEYS__i18n[mk]
    scope = form_keys.nil? ? "activerecord" : "activemodel"
    names = form_keys.nil? ? [mk] : form_keys
    names.each do |key|
      next if key.empty?

      keys << "#{scope}.errors.models.#{key}.attributes.#{a}.#{ty}"
      keys << "#{scope}.errors.models.#{key}.#{ty}"
    end
    keys << "#{scope}.errors.messages.#{ty}"
    keys
  end
end
