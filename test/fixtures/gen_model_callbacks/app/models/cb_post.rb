# Callbacks by name, as a Rails model declares them: each writes a line to
# CB_LOG when the body asks for it ("trace"), or does what the title says.
CB_LOG = Array.new(0) { "" }

class CbPost
  has_many :cb_notes, dependent: :destroy

  validates :body, length: { maximum: 20 }

  before_validation :v_before, :v_create, if: :trace?
  before_validation :v_update, on: :update, if: :trace?
  before_validation :v_context, on: %i[publish archive]
  before_validation :stop_validation, if: :"stop_validation?"
  after_validation :v_after, if: [:trace?, :titled?]
  after_validation :v_late

  before_save :s_before, :s_stop
  include CbTracked
  before_save(prepend: true) { |post| CB_LOG << "s_block" if post.body == "trace" }
  around_save :s_around, if: :trace?
  before_save :s_inside,
              if: :trace?,
              unless: [:untitled?, :tracked?]
  after_save :s_after, :s_raise
  after_save { |post| CB_LOG << "s_after_block" if post.body == "trace" }
  after_save :s_again

  before_create "c_before", if: :trace?
  around_create :c_around, if: :trace?
  around_create :c_stops, if: :silent?
  after_create :c_after, if: :trace?
  before_update :u_before, if: :trace?
  around_update :u_around, if: :trace?
  after_update :u_after, if: :trace?

  before_destroy :d_before
  around_destroy :d_around, if: :trace?
  after_destroy :d_after, if: :trace?

  after_touch :t_after
  before_commit :x_before, if: :trace?
  after_commit :x_commit, if: :trace?
  after_create_commit :x_created, if: :trace?
  after_commit :x_changed, on: [:update, :destroy], if: :trace?
  after_rollback :x_rollback

  def self.notes_every_save
    after_save :s_noted, if: :trace?
  end
  notes_every_save

  # One name for two callbacks: only the first kind of the two is a
  # duplicate.
  before_save :twice, if: :trace?
  after_save :twice, if: :trace?
  before_save :twice, if: :trace?

  attr_accessor :halting

  def trace? = body == "trace"

  private

  def note(text)
    CB_LOG << text
    nil
  end

  def titled? = title != ""
  def untitled? = title == ""
  def silent? = title == "silent"
  def stop_validation? = title == "stop validation"
  def stop_validation = throw(:abort)

  def v_before = note("v_before")
  def v_create = note("v_create")
  def v_update = note("v_update")
  def v_context = note("v_context")
  def v_after = note("v_after errors=#{errors.full_messages.size}")

  def v_late
    errors.add(:title, "is late") if title == "late"
  end

  def s_before
    note("s_before") if trace?
  end

  def s_stop
    CbPost.transaction { throw :abort } if title == "stop inside"
    return unless title == "stop save"

    CbNote.create!(text: "from s_stop")
    throw :abort
  end

  def s_around
    note("s_around<")
    yield
    note("s_around>")
  end

  def s_inside = note("s_inside")

  def s_after
    note("s_after") if trace?
  end

  def s_raise
    raise ArgumentError, "s_raise" if title == "raise"
  end

  # Saves the record again, twice.
  def s_again
    return unless title == "again" && saves < 2

    note("s_again #{saves}")
    update!(saves: saves + 1)
  end

  def s_noted = note("s_noted")

  def c_before
    note("c_before")
    throw :abort if title == "stop create"
  end

  def c_around
    note("c_around<")
    yield
    note("c_around>")
  end

  def c_stops = note("c_stops")
  def c_after = note("c_after id=#{id > 0}")

  def u_before
    note("u_before")
    throw :abort if title == "stop update"
  end

  def u_around(&block)
    note("u_around<")
    block.call
    note("u_around>")
  end

  def u_after = note("u_after #{saved_change_to_title?}")

  def d_before
    note("d_before") if trace?
    throw :abort if title == "keep"
  end

  def d_around
    note("d_around<")
    yield
    note("d_around>")
  end

  def d_after = note("d_after persisted=#{persisted?}")

  def t_after
    note("t_after") if trace?
    raise ArgumentError, "t_after" if title == "raise"
  end

  def x_before
    note("x_before in=#{Cybertrain::DB.in_transaction?}")
    raise ArgumentError, "x_before" if title == "raise before commit"
  end

  def x_commit = note("x_commit in=#{Cybertrain::DB.in_transaction?}")
  def x_created = note("x_created")
  def x_changed = note("x_changed")
  def x_rollback = note("x_rollback #{title}")
  def twice = note("twice")
end
