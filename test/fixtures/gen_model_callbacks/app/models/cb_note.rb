# after_find and after_initialize, and a child that keeps itself.
class CbNote
  belongs_to :cb_post, optional: true

  after_initialize :n_init, :n_default
  after_find :n_found
  before_destroy :n_keep

  private

  def n_init = CB_LOG << "init #{new_record? ? "new" : id} #{text}"

  def n_default
    self.text = "default" if new_record? && text == ""
  end

  def n_found = CB_LOG << "found #{id} #{text}"

  def n_keep
    throw :abort if text == "keep"
  end
end
