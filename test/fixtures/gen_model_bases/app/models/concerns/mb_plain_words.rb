# Class methods that need nothing of the model: the concern has them too.
module MbPlainWords
  extend ActiveSupport::Concern

  module ClassMethods
    def shout(text) = text.upcase + "!"

    def joined(*words)
      out = words.map { |w| w.strip }
      out.join("-")
    end
  end
end
