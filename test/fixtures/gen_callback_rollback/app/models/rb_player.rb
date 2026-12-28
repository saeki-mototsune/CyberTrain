# spin_up and strict? are in both subclasses, not here.
class RbPlayer
  def self.log_twice(first, second)
    before_save { |_record| RB_LOG << first }
    before_save { |_record| RB_LOG << second }
  end

  before_save { |_record| RB_LOG << "first" }
  log_twice "macro 1", "macro 2"
  include RbLogged
  before_save :spin_up
  validates :name, presence: true, if: :strict?
  attribute :loud, :boolean, default: false
  alias_method :noisy?, :loud?
  before_save :shout, if: :loud?
  after_initialize { |player| RB_LOG << "init #{player.name}" if player.name == "copied" }

  def shout
    RB_LOG << "shout"
  end
end
