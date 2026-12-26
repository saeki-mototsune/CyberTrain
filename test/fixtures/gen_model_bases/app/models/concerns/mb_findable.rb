# Class methods that need the model for self, and a module of them.
module MbFindable
  extend ActiveSupport::Concern

  LIMIT = 2

  class_methods do
    def find_titled(title, note: nil)
      found = where(title: title)
      found = found.where(note: note) if note
      found.first
    end

    def firsts = order(:id).limit(LIMIT).to_a.map { |x| x.title }

    def kept(word)
      @kept = word if word
      "#{name} #{@kept}"
    end
  end

  def twin = self.class.find_titled(title)
end
