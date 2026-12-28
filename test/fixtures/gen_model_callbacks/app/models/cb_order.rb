# The order Rails 8 runs callbacks in, with around ones between the others.
class CbOrder
  after_save :a_outside
  around_save :r_outer
  before_save :b_one, :b_two
  around_save { |_order, save| CB_LOG << "r_block<"; save.call; CB_LOG << "r_block>" }
  after_save :a_inside, :a_last
  around_save :r_first, prepend: true
  after_save(:a_named) { |_order| CB_LOG << "a_block" }
  before_save :b_one

  def b_one = CB_LOG << "b_one"
  def b_two = CB_LOG << "b_two"
  def a_outside = CB_LOG << "a_outside"
  def a_inside = CB_LOG << "a_inside"
  def a_last = CB_LOG << "a_last"
  def a_named = CB_LOG << "a_named"

  # Takes the exception of what it runs around.
  def r_outer
    CB_LOG << "r_outer<"
    yield
    CB_LOG << "r_outer>"
  rescue ArgumentError => e
    CB_LOG << "rescued #{e.message}"
  end

  def r_first
    CB_LOG << "r_first<"
    yield if title != "no yield"
    CB_LOG << "r_first>"
  ensure
    CB_LOG << "r_first ensure"
  end

  after_create { |order| raise ArgumentError, "after_create" if order.title == "raise" }
end
