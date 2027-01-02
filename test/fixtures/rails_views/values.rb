# What every template of test/fixtures/rails_views is given, in Rails
# (script/rails-view-parity) and here (test/rails_views.rb). Plain values
# only, the same on every run, but for three records, of the class that each side
# defines as RailsViewPost. Each call builds them anew, so a template may change
# what it gets.
module RailsViewValues
  # The instance variables, by their names without the @.
  def self.assigns
    {
      "title" => "Ivar title",
      "count" => 7,
      "list" => [10, 20],
      "user" => { name: "Zoe", admin: true },
      "closed" => false,
      "post" => RailsViewPost.make(9, "Ivar post")
    }
  end

  # The locals. `title` and `count` are also instance variables, with other
  # values.
  def self.locals
    {
      "title" => "Tea & <b>cake</b>",
      "name" => "Ann",
      "text" => "the quick brown fox",
      "count" => 3,
      "zero" => 0,
      "price" => 12.5,
      "nothing" => nil,
      "yes" => true,
      "no" => false,
      "blank" => "",
      "kind" => :draft,
      "numbers" => [3, 1, 2],
      "words" => ["apple", "<fig>", "cherry"],
      "pairs" => [["a", 1], ["b", 2]],
      "nested" => [["x", [1, 2]], ["y", [3, 4]]],
      "span" => (1..5),
      "stock" => { "tea" => 3, "milk" => 0 },
      "options" => { size: "L", color: "red" },
      "labels" => { 1 => "one", 2 => "two" },
      "people" => [
        { name: "Ann", age: 30, tags: ["x", "y"] },
        { name: "Bob", age: 25, tags: ["z"] },
        { name: "Cy", age: 30, tags: ["x"] }
      ],
      "time" => Time.utc(2026, 1, 2, 3, 4, 5),
      "post" => RailsViewPost.make(7, "Tea & <b>"),
      "draft" => RailsViewPost.make(nil, nil)
    }
  end
end
