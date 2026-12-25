# The lists of articles are read newest first, and a title is taken once:
# the model's `uniqueness: true` says so to a reader, the unique index holds
# when two requests come at once.
class IndexArticlesOnTitleAndCreatedAt < Cybertrain::Migration::Base
  def change
    add_index "articles", ["title"], unique: true
    add_index "articles", ["created_at"]
  end
end
