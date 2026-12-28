# A single table inheritance subclass: it has CbPost's callbacks, takes one
# out, narrows one, moves one to its own place and adds its own.
class CbGuide < CbPost
  include CbTracked

  skip_callback :save, :before, :s_inside
  skip_callback :save, :after, :s_after, if: :plain?
  before_save :s_before
  before_save :g_before, prepend: true
  after_save :g_after
  after_find :g_found
  after_initialize { |guide| CB_LOG << "g_init new=#{guide.new_record?} #{guide.title}" }

  private

  def plain? = title == "plain"
  def g_before = CB_LOG << "g_before"
  def g_after = CB_LOG << "g_after"
  def g_found = CB_LOG << "g_found #{title}"

  # CbPost's name, overridden.
  def s_noted = CB_LOG << "g_noted"
end
