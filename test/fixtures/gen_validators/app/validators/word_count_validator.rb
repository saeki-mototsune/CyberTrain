# An EachValidator whose rule takes a Range (`word_count: 1..2` passes
# `in: 1..2`) and that keeps an option of its own.
class WordCountValidator < Cybertrain::EachValidator
  def validate_each(record, attribute, value)
    words = value.to_s.split(" ").size
    range = options[:in]
    case range
    when Range
      record.errors.add(attribute, "has #{words} words") unless range.cover?(words)
    end
    nil
  end
end
