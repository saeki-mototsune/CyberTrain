require "cybertrain/i18n"

module Enumerable
  # The items as a text for people: "a", "a and b", "a, b, and c". The words
  # between them are the current locale's `support.array.*`, which the
  # bundled dictionaries have for English and Japanese, unless given.
  # @param words_connector [String, nil]
  # @param two_words_connector [String, nil]
  # @param last_word_connector [String, nil]
  # @return [String]
  # @api public
  def to_sentence(words_connector: nil, two_words_connector: nil, last_word_connector: nil)
    items = map { |item| "#{item}" }
    return "" if items.empty?
    return items[0].to_s if items.size == 1

    if items.size == 2
      between = two_words_connector || I18n.find_translation("support.array.two_words_connector") || " and "
      return "#{items[0]}#{between}#{items[1]}"
    end
    between = words_connector || I18n.find_translation("support.array.words_connector") || ", "
    last = last_word_connector || I18n.find_translation("support.array.last_word_connector") || ", and "
    first = items[0, items.size - 1].join(between)
    "#{first}#{last}#{items[items.size - 1]}"
  end
end
