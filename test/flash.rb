require "cybertrain/test"
require "cybertrain/flash"
require "cybertrain/session"

test "value set in request 1 visible in request 2 and gone in request 3" do
  session = Cybertrain::Session.new

  # Request 1: set a flash value, then persist it at the end of the request.
  flash1 = Cybertrain::Flash.load(session)
  assert_nil flash1[:notice]
  flash1[:notice] = "created"
  Cybertrain::Flash.store(flash1, session)

  # Request 2: the value set in request 1 is visible now...
  flash2 = Cybertrain::Flash.load(session)
  assert_equal "created", flash2[:notice]
  Cybertrain::Flash.store(flash2, session)

  # Request 3: ...but gone, since request 2 did not re-queue it.
  flash3 = Cybertrain::Flash.load(session)
  assert_nil flash3[:notice]
end

test "flash.now is visible only in the current request" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash.now[:alert] = "careful"
  assert_equal "careful", flash[:alert]
  assert_equal "careful", flash.now[:alert]

  Cybertrain::Flash.store(flash, session)
  next_flash = Cybertrain::Flash.load(session)
  assert_nil next_flash[:alert]
end

test "[]= queues for the next request, not the current one" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash[:notice] = "queued"
  assert_nil flash[:notice]

  Cybertrain::Flash.store(flash, session)
  next_flash = Cybertrain::Flash.load(session)
  assert_equal "queued", next_flash[:notice]
end

test "each iterates current values in insertion order" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash.now[:a] = "1"
  flash.now[:b] = "2"
  flash.now[:c] = "3"

  seen = []
  flash.each { |k, v| seen << "#{k}=#{v}" }
  assert_equal ["a=1", "b=2", "c=3"], seen
end

test "keys and empty?" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  assert flash.empty?
  assert_equal [], flash.keys

  flash.now[:notice] = "hi"
  refute flash.empty?
  assert_equal ["notice"], flash.keys
end

test "store does not touch the session when nothing was queued" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash.now[:alert] = "seen only now"   # now, not queued
  Cybertrain::Flash.store(flash, session)
  refute session.key?("_flash")
end

# --- Rails' other names (docs/design.md D266) ---------------------------------

# The flash of a request after one that set notice, alert and info.
def flash_with_three(session)
  first = Cybertrain::Flash.load(session)
  first[:notice] = "n"
  first[:alert] = "a"
  first[:info] = "i"
  Cybertrain::Flash.store(first, session)
  Cybertrain::Flash.load(session)
end

# What the request after this one reads.
def flash_after(flash, session)
  Cybertrain::Flash.store(flash, session)
  Cybertrain::Flash.load(session).to_h
end

test "keep takes one message, or all, to the next request too" do
  session = Cybertrain::Session.new
  flash = flash_with_three(session)
  flash.keep(:notice)
  assert_equal "n", flash[:notice]
  assert_equal({ "notice" => "n" }, flash_after(flash, session))

  flash = flash_with_three(session)
  flash.keep
  flash[:alert] = "newer"
  assert_equal({ "notice" => "n", "alert" => "newer", "info" => "i" }, flash_after(flash, session))

  # A message set for the next request is not replaced by the one kept, and
  # one that is not there is not made.
  flash = flash_with_three(session)
  flash[:notice] = "newer"
  flash.keep
  flash.keep(:none)
  assert_equal({ "notice" => "newer", "alert" => "a", "info" => "i" }, flash_after(flash, session))
end

test "discard leaves a message to this request alone" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash[:notice] = "now only"
  flash[:alert] = "next"
  flash.discard(:notice)
  assert_equal "now only", flash[:notice]
  assert_equal({ "alert" => "next" }, flash_after(flash, session))

  flash = flash_with_three(session)
  flash.keep
  flash.discard
  assert_equal "n", flash[:notice]
  assert_equal({}, flash_after(flash, session))
end

test "delete and clear, for this request and the next" do
  session = Cybertrain::Session.new
  flash = flash_with_three(session)
  flash.keep
  flash.delete(:notice)
  assert_nil flash[:notice]
  refute flash.key?(:notice)
  assert_equal ["alert", "info"], flash.keys
  assert_equal({ "alert" => "a", "info" => "i" }, flash_after(flash, session))
  flash = flash_with_three(session)
  flash.keep
  flash.clear
  assert flash.empty?
  assert_equal({}, flash_after(flash, session))
end

test "notice, alert, key?, any? and to_h" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  refute flash.any?
  assert_nil flash.notice
  flash = flash_with_three(session)
  assert_equal "n", flash.notice
  assert_equal "a", flash.alert
  assert flash.key?(:notice)
  assert flash.key?("alert")
  refute flash.key?(:none)
  assert flash.any?
  assert_equal({ "notice" => "n", "alert" => "a", "info" => "i" }, flash.to_h)
  assert_equal ["notice:n", "alert:a", "info:i"], flash.map { |k, v| "#{k}:#{v}" }

  flash = Cybertrain::Flash.new
  flash.notice = "queued"
  flash.alert = nil
  assert_equal({ "notice" => "queued" }, flash_after(flash, session))
  flash = Cybertrain::Flash.new
  flash.now.notice = "here"
  flash.now.alert = "there"
  assert_equal "here", flash.notice
  assert_equal "there", flash.now.alert
  assert_equal "here", flash.now.notice
end

test "flash.now over a queued message is this request's alone" do
  session = Cybertrain::Session.new
  flash = Cybertrain::Flash.load(session)
  flash[:notice] = "queued"
  flash[:alert] = "next"
  flash.now[:notice] = "now"
  assert_equal "now", flash[:notice]
  assert_equal({ "alert" => "next" }, flash_after(flash, session))
  flash = flash_with_three(session)
  flash.keep
  flash.now.notice = "again"
  flash.now.alert = nil
  assert_equal "again", flash[:notice]
  assert_nil flash[:alert]
  assert_equal({ "info" => "i" }, flash_after(flash, session))
  # Kept, or queued, after it: the next request's too.
  flash = Cybertrain::Flash.new
  flash.now[:notice] = "n"
  flash.keep(:notice)
  assert_equal({ "notice" => "n" }, flash_after(flash, session))
end

Cybertrain::Test.run!
