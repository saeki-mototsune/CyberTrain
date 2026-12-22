require "stringio"
require "cybertrain/db"
require "cybertrain/db/sqlite/cli"
require "cybertrain/websocket"
require "cybertrain/test/websocket_receiver"
require "cybertrain/test"

# Cybertrain::WebSocket.send_text / send_binary: sending on a feed's
# connection from a thread that is not the feed's own (docs/design.md D199).
#
# As in test/websocket_subscription.rb the feeds are real threads against
# Cybertrain::Test::WebSocketReceiver; each test starts only its own feed.
# A feed whose on_message waits on a Queue stands for one that is busy: what
# a test sends then stays in the Outbox until the test lets go. Every wait is
# bounded; ports and timings are never printed.
#
# The snapshot comes from the compiled binary (spikes/NOTES.md rule 23):
# script/regen-snapshot test/websocket_send.rb.

WSS = Cybertrain::WebSocket

SEND_LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(SEND_LOG)
WSS.random_source = -> { 0.5 }

# What the callbacks saw (constants: NOTES rule 64). SEND_BUSY is told when a
# feed's on_message has begun to wait on SEND_RELEASE.
SEND_GOT = Array.new(0) { "" }
SEND_TICKS = Array.new(0) { "" }
SEND_REFUSED = Array.new(0) { "" }
SEND_LEFT = Array.new(0) { "" }
SEND_BUSY = Queue.new
SEND_RELEASE = Queue.new

def step(kind, data = "")
  Cybertrain::Test::WsStep.new(kind, data)
end

def mono_now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def receiver_for(max, steps_list)
  rx = Cybertrain::Test::WebSocketReceiver.new(max: max, accept_window: 10.0, read_timeout: 8.0)
  i = 0
  while i < steps_list.size
    rx.ws_script(steps_list[i])
    i += 1
  end
  rx.start
  rx
end

def payloads_of(rx, opcode)
  out = Array.new(0) { "" }
  rx.ws_received(0.0).each { |frame| out << frame.rec_data if frame.rec_opcode == opcode }
  out
end

def await_payloads(rx, opcode, count, wait)
  ends_at = mono_now + wait
  sleep(0.02) while payloads_of(rx, opcode).size < count && mono_now < ends_at
  payloads_of(rx, opcode)
end

def await_connected(name, wait)
  ends_at = mono_now + wait
  sleep(0.02) while !WSS.feed_status(name).connected? && mono_now < ends_at
  WSS.feed_status(name).connected?
end

def await_size(list, count, wait)
  ends_at = mono_now + wait
  sleep(0.02) while list.size < count && mono_now < ends_at
  list.size >= count
end

# Sends, and says how it went: "ok", or the error's class, stage, sent? and
# message.
def outcome_of(name, text, wait)
  WSS.send_text(name, text, wait: wait)
  "ok"
rescue Cybertrain::WebSocket::Error => e
  "#{e.class.name.split('::').last} #{e.stage} #{e.sent?} #{e.message}"
end

# The message of the ArgumentError a send raises, "" when it raises none.
def refused_of(name, text)
  WSS.send_text(name, text)
  ""
rescue ArgumentError => e
  e.message
end

# Through a method (NOTES rule 21).
def spawn_sender(name, text, wait, outcomes)
  Thread.new { outcomes << outcome_of(name, text, wait) }
end

def spawn_burst(name, label, count, outcomes)
  Thread.new do
    i = 0
    while i < count
      outcomes << outcome_of(name, "#{label}#{i}", 10)
      i += 1
    end
  end
end

def spawn_ring(waker, after)
  Thread.new do
    sleep(after)
    waker.waker_ring
  end
end

def subscribe_plain(name, url)
  WSS.subscribe(name, url, timeout: 1, allow_private: true)
     .on_message { |conn, data| SEND_GOT << "#{conn.last_opcode}:#{data}" }
end

# "hold" keeps the feed's thread in the callback until SEND_RELEASE; "hold, then
# close" then closes the connection too.
def subscribe_busy(name, url)
  WSS.subscribe(name, url, allow_private: true)
     .on_message do |conn, data|
       if data.start_with?("hold")
         SEND_BUSY << "busy"
         SEND_RELEASE.pop(timeout: 20)
         conn.close if data == "hold, then close"
       end
     end
end

def subscribe_echoer(url)
  WSS.subscribe("echoer", url, allow_private: true)
     .on_open { |conn| WSS.send_text("echoer", "from on_open") }
     .on_message do |conn, data|
       if data == "question"
         SEND_REFUSED << refused_of("echoer", "caf\xE9".b)
         WSS.send_binary("echoer", "re:#{data}")
       end
     end
end

# Its callback says when it runs, waits, then removes its own feed: with
# sends of others waiting, and one of its own after.
def subscribe_quitter(url)
  WSS.subscribe("quitter", url, allow_private: true)
     .on_message do |conn, data|
       SEND_BUSY << "busy"
       SEND_RELEASE.pop(timeout: 20)
       SEND_LEFT << "removed #{WSS.unsubscribe("quitter")}"
       SEND_LEFT << refused_of("quitter", "x")
       conn.send_text("bye")
     end
end

def subscribe_down(url)
  WSS.subscribe("down", url, allow_private: true)
     .on_message { |conn, data| SEND_GOT << data }
     .on_tick(1) { |conn| SEND_TICKS << outcome_of("down", "tick", 5) }
end

def start_only(name)
  WSS.start!(Cybertrain::Config.new, only: [name])
end

def open_descriptors
  Dir.exist?("/proc/self/fd") ? Dir.children("/proc/self/fd").size : 0
end

# ---- the pieces ---------------------------------------------------------------

test "a ringing Waker ends receive early and loses nothing" do
  rx = receiver_for(1, [[step("accept"), step("split_frame", "late"), step("echo_until_close")]])
  ws = WSS::Client.connect(rx.url("/"), allow_private: true)
  waker = Cybertrain::Net::Waker.new
  ws.ws_waker = waker
  started = mono_now
  # The frame's header is there, its payload comes a second later.
  spawn_ring(waker, 0.2)
  assert_nil ws.receive(10)
  assert mono_now - started < 5.0
  assert waker.waker_rung?
  # While it rings receive does not wait; hushed, it does.
  assert_nil ws.receive(10)
  assert mono_now - started < 5.0
  waker.waker_hush
  refute waker.waker_rung?
  msg = ws.receive(10)
  assert_equal "late", msg.ws_data
  # Rung during a close, it does not cut the wait for the server's answer.
  waker.waker_ring
  ws.close
  waker.waker_close
  waker.waker_close
  waker.waker_ring
  refute ws.ws_open?
  rx.stop
end

test "a closed Outbox leaves no descriptor open and takes nothing more" do
  rx = receiver_for(1, [[step("accept"), step("echo_until_close")]])
  ws = WSS::Client.connect(rx.url("/"), allow_private: true)
  before = open_descriptors
  50.times do
    outbox = WSS::Outbox.new(ws)
    outbox.outbox_offer(WSS::OutboxItem.new(false, "x"))
    outbox.outbox_end
    outbox.outbox_end
  end
  assert_equal before, open_descriptors
  outbox = WSS::Outbox.new(ws)
  assert outbox.outbox_own_thread?
  waiting = WSS::OutboxItem.new(false, "waiting")
  taken = WSS::OutboxItem.new(false, "taken")
  assert_equal :ok, outbox.outbox_offer(taken)
  assert_equal :ok, outbox.outbox_offer(waiting)
  assert_equal "taken", outbox.outbox_take.item_data
  # Taken by the feed's thread, it can no longer be withdrawn; still
  # waiting, it is withdrawn, and never handed out.
  assert_equal :writing, outbox.outbox_settle(taken)
  assert outbox.outbox_waker.waker_rung?
  assert_equal :waiting, outbox.outbox_settle(waiting)
  assert_nil outbox.outbox_take
  refute outbox.outbox_waker.waker_rung?
  outbox.outbox_end
  assert_equal :ended, outbox.outbox_offer(waiting)
  ws.close
  rx.stop
end

# ---- refused at once ----------------------------------------------------------

test "a send to an unknown feed or with a bad wait is an ArgumentError" do
  subscribe_plain("idle", "ws://127.0.0.1:9/")
  assert_equal "WebSocket send: no subscription named \"nope\"", assert_raises("ArgumentError") { WSS.send_text("nope", "x") }
  assert_includes assert_raises("ArgumentError") { WSS.send_text("idle", "x", wait: 0) }, "wait must be a positive"
  assert_includes assert_raises("ArgumentError") { WSS.send_binary("idle", "x", wait: -1) }, "wait must be a positive"
end

test "a send where the feeds do not run says so" do
  assert_equal "ClosedError connect false WebSocket send to \"idle\": the feeds do not run in this process; " \
               "the message was not sent", outcome_of("idle", "x", 5)
end

test "a send while disconnected raises at once and is not kept for the next connection" do
  # A port nothing listens on any more.
  gone = Cybertrain::Test::WebSocketReceiver.new(max: 1, accept_window: 1.0, read_timeout: 1.0)
  gone.start
  gone.stop
  subscribe_down(gone.url("/"))
  assert start_only("down")
  # The feed's own on_tick is told too, rather than waiting for itself.
  assert await_size(SEND_TICKS, 1, 5.0)
  assert_equal "ClosedError connect false WebSocket send to \"down\": the feed is not connected " \
               "(connecting, or waiting to reconnect); the message was not sent", SEND_TICKS[0]
  started = mono_now
  assert_equal SEND_TICKS[0], outcome_of("down", "x", 10)
  assert mono_now - started < 5.0
  # A feed this process was not asked to run.
  assert_equal "ClosedError connect false WebSocket send to \"idle\": this process does not run the feed; " \
               "the message was not sent", outcome_of("idle", "x", 5)
  WSS.stop!
end

# ---- sent ---------------------------------------------------------------------

test "a send wakes the feed, and text and binary arrive as sent" do
  rx = receiver_for(1, [[step("accept"), step("echo_until_close")]])
  subscribe_plain("plain", rx.url("/"))
  assert start_only("plain")
  assert await_connected("plain", 5.0)
  assert_nil WSS.send_text("plain", "caf\u00e9")
  assert_nil WSS.send_binary("plain", "\x00\xFF".b)
  assert await_size(SEND_GOT, 2, 5.0)
  assert_equal 1, payloads_of(rx, 1).size
  assert_equal "caf\u00e9".b, payloads_of(rx, 1)[0].b
  assert_equal ["\x00\xFF".b], payloads_of(rx, 2)
  # One after another on a quiet feed: were each to wait for the end of a
  # one-second receive, these would take about 30 s.
  started = mono_now
  30.times do |i|
    WSS.send_text("plain", "n#{i}")
    sleep(0.01)
  end
  assert mono_now - started < 10.0
  assert_equal 31, await_payloads(rx, 1, 31, 5.0).size
  WSS.stop!
  assert_includes outcome_of("plain", "x", 5), "the feeds do not run in this process"
  rx.stop
end

test "many threads send at once: each message goes out once, in its thread's order" do
  SEND_GOT.clear
  rx = receiver_for(1, [[step("accept"), step("echo_until_close")]])
  subscribe_plain("crowd", rx.url("/"))
  assert start_only("crowd")
  assert await_connected("crowd", 5.0)
  outcomes = Queue.new
  8.times { |t| spawn_burst("crowd", "t#{t}-", 10, outcomes) }
  oks = 0
  80.times { oks += 1 if outcomes.pop(timeout: 10) == "ok" }
  assert_equal 80, oks
  sent = await_payloads(rx, 1, 80, 5.0)
  assert_equal 80, sent.size
  assert_equal 80, sent.uniq.size
  8.times do |t|
    mine = sent.select { |text| text.start_with?("t#{t}-") }
    assert_equal Array.new(10) { |i| "t#{t}-#{i}" }, mine
  end
  # What the server sent back meanwhile arrived too.
  assert await_size(SEND_GOT, 80, 5.0)
  assert_equal 0, WSS.feed_status("crowd").reconnects
  WSS.stop!
  rx.stop
end

test "a feed's own callbacks send without waiting for themselves" do
  rx = receiver_for(1, [[step("accept"), step("expect"), step("send_text", "question"), step("expect"),
                         step("echo_until_close")]])
  subscribe_echoer(rx.url("/"))
  assert start_only("echoer")
  assert_equal ["re:question"], await_payloads(rx, 2, 1, 4.0)
  assert_equal ["from on_open"], payloads_of(rx, 1)
  # Text that is not UTF-8 is refused there too, and the feed goes on.
  assert_equal 1, SEND_REFUSED.size
  assert_includes SEND_REFUSED[0], "must be valid UTF-8"
  assert_equal 0, WSS.feed_status("echoer").reconnects
  refute SEND_LOG.string.include?("\"echoer\" on_")
  WSS.stop!
  rx.stop
end

test "text that is not UTF-8 is refused on the caller's thread, and nothing else is touched" do
  rx = receiver_for(1, [[step("accept"), step("send_text", "hold"), step("echo_until_close")]])
  subscribe_busy("strict", rx.url("/"))
  assert start_only("strict")
  assert_equal "busy", SEND_BUSY.pop(timeout: 5)
  outcomes = Queue.new
  spawn_sender("strict", "good", 15, outcomes)
  # At once, though the feed is busy.
  assert_equal "WebSocket send to \"strict\": a text message must be valid UTF-8 (send_binary sends any bytes)",
               refused_of("strict", "caf\xE9".b)
  SEND_RELEASE << "go"
  assert_equal "ok", outcomes.pop(timeout: 10)
  # Tagged binary, but UTF-8 bytes: sent.
  assert_equal "ok", outcome_of("strict", "caf\u00e9".b, 5)
  assert_equal ["good", "caf\u00e9".b], await_payloads(rx, 1, 2, 5.0).map { |text| text == "good" ? text : text.b }
  assert_equal 0, WSS.feed_status("strict").reconnects
  assert WSS.feed_status("strict").connected?
  WSS.stop!
  rx.stop
end

# ---- given up -----------------------------------------------------------------

test "a send whose wait runs out is never sent, and a full Outbox refuses" do
  rx = receiver_for(1, [[step("accept"), step("send_text", "hold"), step("echo_until_close")]])
  subscribe_busy("busy", rx.url("/"))
  assert start_only("busy")
  assert_equal "busy", SEND_BUSY.pop(timeout: 5)
  assert_equal "TimeoutError queue false WebSocket send to \"busy\": the feed did not get to it within 0.3s; " \
               "the message was not sent", outcome_of("busy", "too late", 0.3)
  # Filled directly, so that it is known to be full.
  outbox = WSS.subscriptions_named("busy")[0].sub_outbox
  refute outbox.outbox_own_thread?
  limit = WSS::Outbox::OUTBOX_LIMIT
  items = Array.new(limit) { |i| WSS::OutboxItem.new(false, "queued #{i}") }
  items.each { |item| assert_equal :ok, outbox.outbox_offer(item) }
  assert_equal "OutboxFullError queue false WebSocket send to \"busy\": 64 messages wait for the feed already; " \
               "the message was not sent", outcome_of("busy", "one too many", 5)
  SEND_RELEASE << "go"
  assert items[limit - 1].item_done.pop(timeout: 10)
  assert_equal "ok", outcome_of("busy", "after", 5)
  sent = await_payloads(rx, 1, limit + 1, 5.0)
  assert_equal Array.new(limit) { |i| "queued #{i}" } + ["after"], sent
  items.each { |item| assert_equal :written, item.item_state }
  WSS.stop!
  rx.stop
end

test "messages that wait when the connection ends are refused, and the next connection does not get them" do
  rx = receiver_for(2, [
    [step("accept"), step("send_text", "hold, then close"), step("echo_until_close")],
    [step("accept"), step("echo_until_close")]
  ])
  subscribe_busy("ending", rx.url("/"))
  assert start_only("ending")
  assert_equal "busy", SEND_BUSY.pop(timeout: 5)
  outcomes = Queue.new
  3.times { |i| spawn_sender("ending", "pending #{i}", 15, outcomes) }
  sleep(0.3)
  SEND_RELEASE << "go"
  3.times do
    outcome = outcomes.pop(timeout: 5).to_s
    assert outcome.start_with?("ClosedError ")
    assert_includes outcome, " false WebSocket send to \"ending\": "
    assert_includes outcome, "; the message was not sent"
  end
  ends_at = mono_now + 8.0
  sleep(0.02) while WSS.feed_status("ending").reconnects < 1 && mono_now < ends_at
  assert_equal "ok", outcome_of("ending", "fresh", 5)
  assert_equal ["fresh"], await_payloads(rx, 1, 1, 5.0)
  WSS.stop!
  rx.stop
end

test "a write the server does not take ends in an error that says it may have been sent" do
  rx = receiver_for(1, [[step("accept"), step("silent", "6")]])
  subscribe_plain("stuck", rx.url("/"))
  assert start_only("stuck")
  assert await_connected("stuck", 5.0)
  # More than the socket buffers hold, so the write stays unfinished.
  big = "x" * 16_000_000
  # A Queue each: the two outcomes come at the same time.
  big_outcome = Queue.new
  behind_outcome = Queue.new
  spawn_sender("stuck", big, 10, big_outcome)
  sleep(0.3)
  spawn_sender("stuck", "behind it", 10, behind_outcome)
  first = big_outcome.pop(timeout: 10).to_s
  second = behind_outcome.pop(timeout: 10).to_s
  assert first.start_with?("TimeoutError write true WebSocket send to \"stuck\": 127.0.0.1:")
  assert_includes first, "; the message may have been sent"
  assert second.start_with?("ClosedError ")
  assert_includes second, " false WebSocket send to \"stuck\": "
  # Logged by the feed's thread, which may be a moment behind its senders.
  ends_at = mono_now + 5.0
  sleep(0.02) while !SEND_LOG.string.include?("\"stuck\" disconnected") && mono_now < ends_at
  assert_includes SEND_LOG.string, "WebSocket \"stuck\" disconnected: Cybertrain::WebSocket::TimeoutError: "
  WSS.stop!
  rx.stop
end

test "a wait that ends during the write says the message may still be sent" do
  rx = receiver_for(1, [[step("accept"), step("silent", "6")]])
  WSS.subscribe("slow", rx.url("/"), timeout: 4, allow_private: true).on_message { |conn, data| SEND_GOT << data }
  assert start_only("slow")
  assert await_connected("slow", 5.0)
  assert_equal "TimeoutError write true WebSocket send to \"slow\": the write had not finished after 1.5s; " \
               "the message may have been sent, or still be", outcome_of("slow", "x" * 16_000_000, 1.5)
  WSS.stop!
  rx.stop
end

# ---- stopped and removed ------------------------------------------------------

test "unsubscribe fails the sends that wait at once, while the callback still runs" do
  rx = receiver_for(1, [[step("accept"), step("send_text", "hold"), step("echo_until_close")]])
  sub = subscribe_busy("removed", rx.url("/"))
  assert start_only("removed")
  assert_equal "busy", SEND_BUSY.pop(timeout: 5)
  outbox = sub.sub_outbox
  items = Array.new(3) { |i| WSS::OutboxItem.new(false, "pending #{i}") }
  items.each { |item| assert_equal :ok, outbox.outbox_offer(item) }
  outcomes = Queue.new
  spawn_sender("removed", "pending too", 15, outcomes)
  sleep(0.3)
  assert WSS.unsubscribe("removed")
  assert_equal "ClosedError queue false WebSocket send to \"removed\": the feed was stopped first; " \
               "the message was not sent", outcomes.pop(timeout: 5)
  items.each { |item| assert_equal :closed, item.item_state }
  # The callback has not returned yet.
  assert WSS.sub_alive?(sub)
  assert_equal "WebSocket send: no subscription named \"removed\"", refused_of("removed", "x")
  # A send that had found the subscription before it was removed.
  assert_equal "the feed was removed", WSS.feed_send_problem(sub)
  assert_equal :ended, outbox.outbox_offer(WSS::OutboxItem.new(false, "x"))
  SEND_RELEASE << "go"
  ends_at = mono_now + 5.0
  sleep(0.02) while WSS.sub_alive?(sub) && mono_now < ends_at
  refute WSS.sub_alive?(sub)
  assert_equal [], payloads_of(rx, 1)
  WSS.stop!
  rx.stop
end

test "a feed that removes itself fails the sends of others and still sends on its connection" do
  rx = receiver_for(1, [[step("accept"), step("send_text", "x"), step("echo_until_close")]])
  subscribe_quitter(rx.url("/"))
  assert start_only("quitter")
  assert_equal "busy", SEND_BUSY.pop(timeout: 5)
  outcomes = Queue.new
  spawn_sender("quitter", "pending", 15, outcomes)
  sleep(0.3)
  SEND_RELEASE << "go"
  assert_includes outcomes.pop(timeout: 5).to_s, "ClosedError queue false WebSocket send to \"quitter\": "
  assert await_size(SEND_LEFT, 2, 5.0)
  assert_equal ["removed true", "WebSocket send: no subscription named \"quitter\""], SEND_LEFT
  assert_equal 1, await_payloads(rx, 8, 1, 5.0).size
  assert_equal ["bye"], payloads_of(rx, 1)
  WSS.stop!
  rx.stop
end

test "stop! and unsubscribe wake a feed that waits for a message" do
  # Five of each: were each to wait for the end of a one-second receive,
  # ten would take about 10 s.
  took = 0.0
  5.times do |i|
    rx = receiver_for(2, [[step("accept"), step("echo_until_close")], [step("accept"), step("echo_until_close")]])
    subscribe_plain("quiet#{i}", rx.url("/"))
    assert start_only("quiet#{i}")
    assert await_connected("quiet#{i}", 5.0)
    sleep(0.05)
    started = mono_now
    WSS.stop!
    took += mono_now - started
    assert start_only("quiet#{i}")
    assert await_connected("quiet#{i}", 5.0)
    sleep(0.05)
    started = mono_now
    assert WSS.unsubscribe("quiet#{i}")
    took += mono_now - started
    WSS.stop!
    rx.stop
  end
  assert took < 5.0
end

Cybertrain::Test.run!
