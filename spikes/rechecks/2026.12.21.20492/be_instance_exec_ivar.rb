# Spinel feedback BE (docs/spinel-feedback.md): instance_exec of a stored
# block compiles and calls the receiver's methods, but an instance variable
# in a block registered in a class body reads nil, with no error and no
# warning at run time. The first line is the shape of
# `before_action { puts @user }`; the second is the same block with a reader
# in place of the ivar; the third passes the receiver, as CyberTrain does.
# CRuby prints:
#   ivar: "ann"
#   reader: "ann"
#   argument: "ann"
#
#   spinel spikes/rechecks/2026.12.21.20492/be_instance_exec_ivar.rb -O 0 -o "$TMPDIR/be" && "$TMPDIR/be"
class Base
  BLOCKS = []

  def self.register(&block)
    BLOCKS << block
  end

  attr_reader :user

  def initialize
    @user = "ann"
  end

  def run
    BLOCKS.each { |b| instance_exec(self, &b) }
  end
end

class Page < Base
  register { puts "ivar: #{@user.inspect}" }
  register { puts "reader: #{user.inspect}" }
  register { |page| puts "argument: #{page.user.inspect}" }
end

Page.new.run
