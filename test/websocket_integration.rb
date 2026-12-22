# The WebSocket client and its long-lived feeds compiled together with the
# whole framework.
#
# test/websocket_client.rb and test/websocket_subscription.rb require only
# the WebSocket files, so a method name they share with another framework
# file (WebSocket.status next to DB::CLI.status and Migrator#status:
# spikes/NOTES.md rules 10, 34 and 41) would compile there and break only
# once both are in one program, which every application binary is. This
# program requires the framework entry point, cybertrain/websocket and the
# TLS layer (the openssl package, rule 62), and runs one feed the way
# Application#serve does: Background.start_all, a message into on_message,
# feed_status, Background.stop_all. Every wait is bounded; ports and timings
# are never printed.
#
# It links SQLite through FFI, so it cannot run under CRuby: its snapshot
# comes from the compiled binary (spikes/NOTES.md rule 23):
# script/regen-snapshot test/websocket_integration.rb.
require "stringio"
require "cybertrain"
require "cybertrain/websocket"
require "cybertrain/net/tls"
require "cybertrain/test/websocket_receiver"
require "cybertrain/test"

LOG = StringIO.new
Cybertrain.logger = Cybertrain::Logger.new(LOG)
Cybertrain::WebSocket.random_source = -> { 0.5 }

# What the feed received (a constant: NOTES rule 64).
GOT = Array.new(0) { "" }

def mono_now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def await_got(count, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if GOT.size >= count

    sleep(0.05)
  end
  GOT.size >= count
end

def subscribe_trades(url)
  Cybertrain::WebSocket.subscribe("trades", url, allow_private: true)
    .on_open { |conn| conn.send_text("subscribe") }
    .on_message { |conn, data| GOT << "#{conn.last_opcode}:#{data}" }
end

test "a feed runs through Background next to the whole framework" do
  rx = Cybertrain::Test::WebSocketReceiver.new(max: 1, accept_window: 10.0, read_timeout: 5.0)
  rx.ws_script([Cybertrain::Test::WsStep.new("accept"), Cybertrain::Test::WsStep.new("expect"),
                Cybertrain::Test::WsStep.new("send_text", "tick"), Cybertrain::Test::WsStep.new("echo_until_close")])
  rx.start
  subscribe_trades(rx.url("/trades"))
  assert_equal 1, Cybertrain::Background.start_all(Cybertrain::Config.new)
  assert await_got(1, 5.0)
  assert_equal ["text:tick"], GOT
  assert Cybertrain::WebSocket.feed_status("trades").connected?
  # From outside the callbacks, on the feed's connection (D199).
  assert_nil Cybertrain::WebSocket.send_text("trades", "order")
  assert_nil Cybertrain::WebSocket.send_binary("trades", "bytes", wait: 2)
  assert await_got(3, 5.0)
  assert_nil Cybertrain::Background.stop_all
  refute Cybertrain::WebSocket.running?
  refute Cybertrain::WebSocket.feed_status("trades").connected?
  frames = rx.ws_received(0.0)
  assert_equal "subscribe", frames[0].rec_data
  assert_equal "order", frames[1].rec_data
  assert_equal "bytes", frames[2].rec_data
  rx.stop
end

# A second feed, for the lease tests: the first one's receiver is gone,
# so these start only this one.
QUOTES = Array.new(0) { "" }

def subscribe_quotes(url)
  Cybertrain::WebSocket.subscribe("quotes", url, allow_private: true)
    .on_message { |conn, data| QUOTES << data }
end

def await_quotes(count, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if QUOTES.size >= count

    sleep(0.05)
  end
  QUOTES.size >= count
end

def await_connected(name, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if Cybertrain::WebSocket.feed_status(name).connected?

    sleep(0.05)
  end
  false
end

def await_log(text, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if LOG.string.include?(text)

    sleep(0.05)
  end
  LOG.string.include?(text)
end

test "one process at a time runs a feed: a standby takes it over, and a lost lease disconnects (D174)" do
  Cybertrain::DB.connect(":memory:")
  Cybertrain::WebSocket.feed_lease_ttl = 3
  lease = Cybertrain::Lease
  rx = Cybertrain::Test::WebSocketReceiver.new(max: 2, accept_window: 30.0, read_timeout: 10.0)
  step = Cybertrain::Test::WsStep
  rx.ws_script([step.new("accept"), step.new("send_text", "q1"), step.new("echo_until_close")])
  rx.start
  subscribe_quotes(rx.url("/quotes"))
  # Another process runs the feed: this one waits, unconnected, and
  # writes no status row.
  assert lease.acquire("feed:quotes", "other:1", Cybertrain::SharedClock.shared_seconds, ttl: 60)
  assert Cybertrain::WebSocket.start!(Cybertrain::Config.new, only: ["quotes"])
  assert await_log("WebSocket \"quotes\" standby: other:1 runs this feed", 3.0)
  sleep 1.0
  assert_equal 0, rx.received_count
  refute Cybertrain::WebSocket.feed_status("quotes").connected?
  assert_equal 0, Cybertrain::WebSocket.publish_status(Cybertrain::SharedClock.shared_seconds)
  # Nor can it send for the feed (D199).
  assert_equal "WebSocket send to \"quotes\": another process runs the feed (this one is on standby); " \
               "the message was not sent",
               assert_raises("Cybertrain::WebSocket::ClosedError") { Cybertrain::WebSocket.send_text("quotes", "x") }
  # It hands the feed back: the standby takes the lease at its next try.
  lease.release("feed:quotes", "other:1")
  assert await_quotes(1, 8.0)
  assert LOG.string.include?("WebSocket \"quotes\" took over the feed")
  assert_equal Cybertrain::WebSocket.status_process, lease.lease_holder("feed:quotes")
  # The lease passes to another process (this one's renewals were late):
  # the next renewal, within a second, sees it and disconnects.
  Cybertrain::DB.with { |c| c.execute("UPDATE cybertrain_leases SET holder = 'other:2' WHERE name = 'feed:quotes'") }
  assert await_log("WebSocket \"quotes\" lost the feed to other:2; disconnecting", 3.0)
  sleep 0.5
  refute Cybertrain::WebSocket.feed_status("quotes").connected?
  # Handed back again: the feed connects once more, and stop! hands its
  # lease back, so a standby need not wait out the ttl.
  lease.release("feed:quotes", "other:2")
  assert await_connected("quotes", 12.0)
  assert_equal Cybertrain::WebSocket.status_process, lease.lease_holder("feed:quotes")
  assert_nil Cybertrain::WebSocket.stop!
  assert_equal "", lease.lease_holder("feed:quotes")
  rx.stop
end

# A third, removed and subscribed again while the feeds run.
NEWS = Array.new(0) { "" }

def subscribe_news(url)
  Cybertrain::WebSocket.subscribe("news", url, allow_private: true)
    .on_message { |conn, data| NEWS << data }
end

# Its callback outlasts the 2 s unsubscribe waits.
def subscribe_slow_news(url)
  Cybertrain::WebSocket.subscribe("news", url, allow_private: true)
    .on_message do |conn, data|
      NEWS << "begin #{data}"
      sleep(4.0)
      NEWS << "end #{data}"
    end
end

def await_news(count, wait)
  ends_at = mono_now + wait
  while mono_now < ends_at
    return true if NEWS.size >= count

    sleep(0.05)
  end
  NEWS.size >= count
end

def news_receiver(message)
  rx = Cybertrain::Test::WebSocketReceiver.new(max: 1, accept_window: 30.0, read_timeout: 10.0)
  step = Cybertrain::Test::WsStep
  rx.ws_script([step.new("accept"), step.new("send_text", message), step.new("echo_until_close")])
  rx.start
  rx
end

def lease_of(name)
  Cybertrain::Lease.lease_holder("feed:#{name}")
end

test "unsubscribe hands the lease back, and leaves another process's alone (D198)" do
  ws = Cybertrain::WebSocket
  ws.feed_lease_ttl = 30
  ws.unsubscribe("trades")
  ws.unsubscribe("quotes")
  refute ws.start!(Cybertrain::Config.new)
  mine = ws.status_process
  rx = news_receiver("n1")
  subscribe_news(rx.url("/news"))
  assert ws.start_feed("news")
  assert await_news(1, 5.0)
  assert lease_of("news").start_with?(mine)
  assert_equal 1, ws.publish_status(Cybertrain::SharedClock.shared_seconds)
  assert_equal 1, ws::FeedTable.read_feeds.size
  assert ws.unsubscribe("news")
  assert_equal "", lease_of("news")
  assert_equal 0, ws::FeedTable.read_feeds.size
  rx.stop
  # In standby it never had the lease: the other process keeps it, and
  # its row.
  now = Cybertrain::SharedClock.shared_seconds
  assert Cybertrain::Lease.acquire("feed:news", "other:3", now, ttl: 60)
  ws::FeedTable.upsert_feed("news", "other:3", true, now, now, 0, now)
  subscribe_news("ws://127.0.0.1:9/news")
  assert ws.start_feed("news")
  assert await_log("WebSocket \"news\" standby: other:3 runs this feed", 3.0)
  started = mono_now
  assert ws.unsubscribe("news")
  assert mono_now - started < 3.0
  assert_equal "other:3", lease_of("news")
  assert_equal 1, ws::FeedTable.read_feeds.size
  Cybertrain::Lease.release("feed:news", "other:3")
  ws::FeedTable.delete_feed("news", "other:3")
  assert_nil ws.stop!
end

test "a feed still ending and a new one of its name never run together (D198)" do
  ws = Cybertrain::WebSocket
  NEWS.clear
  refute ws.start!(Cybertrain::Config.new)
  rx = news_receiver("old")
  rx2 = news_receiver("new")
  subscribe_slow_news(rx.url("/news"))
  assert ws.start_feed("news")
  assert await_news(1, 5.0)
  old_holder = lease_of("news")
  assert ws.unsubscribe("news")
  # Its callback still runs, so it still holds the lease.
  assert_equal ["begin old"], NEWS
  assert_equal old_holder, lease_of("news")
  subscribe_news(rx2.url("/news"))
  assert ws.start_feed("news")
  assert await_news(3, 12.0)
  assert_equal ["begin old", "end old", "new"], NEWS
  # The old thread's release left the new feed's lease and status alone.
  new_holder = lease_of("news")
  refute new_holder.empty?
  refute new_holder == old_holder
  assert ws.feed_status("news").connected?
  assert_equal 1, ws.publish_status(Cybertrain::SharedClock.shared_seconds)
  assert_nil ws.stop!
  assert_equal "", lease_of("news")
  rx.stop
  rx2.stop
end

Cybertrain::Test.run!
