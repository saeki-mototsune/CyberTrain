# Cybertrain::WebSocket::Outbox -- how a thread that is not a feed's own
# sends on the feed's connection (WebSocket.send_text / send_binary,
# docs/design.md D199).
#
# Only the feed's thread touches the socket: a TLS connection must not be
# read by one thread while another writes to it. So a sender puts an
# OutboxItem in the connection's Outbox and waits on the item; the feed's
# thread, woken from its receive by the Outbox's Net::Waker, takes the item,
# writes the frame and says how that went.
#
# An Outbox belongs to one connection and ends with it: nothing in it is
# carried over to the next one. An item's state changes only under the
# Outbox's lock, so the sender that gives up and the feed's thread that is
# about to write cannot both have it: an item withdrawn is never written.
require "cybertrain/net/socket"
require "cybertrain/websocket/client"

module Cybertrain
  module WebSocket
    # One message on its way to a feed's thread.
    # @api private
    class OutboxItem
      attr_reader :item_binary, :item_data, :item_done
      # The Outbox's lock guards what follows. `item_state`: :waiting (in
      # the Outbox), :writing (the feed's thread has it), :written, or how
      # it failed, :closed, :timeout or :tls.
      attr_reader :item_state, :item_message, :item_stage, :item_sent, :item_close_code

      def initialize(binary, data)
        @item_binary = binary
        @item_data = data
        # Told once, when the item's outcome is known.
        @item_done = Queue.new
        @item_state = :waiting
        @item_message = ""
        @item_stage = :queue
        @item_sent = false
        @item_close_code = 1006
      end

      def item_state!(state)
        @item_state = state
        nil
      end

      # How a write that failed did (stage, sent as in WebSocket::Error).
      def item_failed!(state, message, stage, sent, close_code)
        @item_state = state
        @item_message = message
        @item_stage = stage
        @item_sent = sent
        @item_close_code = close_code
        nil
      end
    end

    # The messages waiting for one connection of a feed. Made by the feed's
    # thread, which must call {#outbox_end} when the connection ends (it
    # closes the Waker's two descriptors).
    # @api private
    class Outbox
      # How many messages may wait at once. Each has a thread waiting for
      # it, so a full Outbox means a feed that is not getting to them.
      OUTBOX_LIMIT = 64

      attr_reader :outbox_client, :outbox_waker

      # @param client [Client] the open connection
      def initialize(client)
        @outbox_client = client
        @outbox_waker = Net::Waker.new
        @outbox_thread = Thread.current
        @outbox_lock = Mutex.new
        # Seeded, then emptied (NOTES rule 9).
        @outbox_items = Array.new(0) { OutboxItem.new(false, "") }
        @outbox_open = true
      end

      # Whether the calling thread is the feed's own (it is in a callback):
      # it writes on the connection itself, since nobody else would.
      def outbox_own_thread?
        Thread.current == @outbox_thread
      end

      # Adds an item and wakes the feed's thread.
      # @return [Symbol] :ok, :full, or :ended when the connection has ended
      def outbox_offer(item)
        answer = :ok
        @outbox_lock.synchronize do
          if !@outbox_open
            answer = :ended
          elsif @outbox_items.size >= OUTBOX_LIMIT
            answer = :full
          else
            @outbox_items << item
            @outbox_waker.waker_ring
          end
        end
        answer
      end

      # The feed's thread takes the oldest item to write it; nil when none
      # waits, and then the Waker is quiet again, so the next receive waits.
      # With items left the Waker stays rung, and the next receive only
      # takes what has already arrived.
      # @return [OutboxItem, nil]
      def outbox_take
        item = nil
        @outbox_lock.synchronize do
          unless @outbox_items.empty?
            item = @outbox_items.shift
            item.item_state!(:writing)
          end
          # Not once stopped: that ring is for the receive that follows.
          @outbox_waker.waker_hush if @outbox_open && @outbox_items.empty?
        end
        item
      end

      # The frame was written to the connection.
      def outbox_written(item)
        @outbox_lock.synchronize { item.item_state!(:written) }
        item.item_done << true
        nil
      end

      # The write failed (see OutboxItem#item_failed!).
      def outbox_failed(item, state, message, stage, sent, close_code)
        @outbox_lock.synchronize { item.item_failed!(state, message, stage, sent, close_code) }
        item.item_done << true
        nil
      end

      # The item's state once its sender has waited. One still waiting is
      # taken out here, under the lock, and so is never written.
      # @return [Symbol] the state; :waiting means withdrawn
      def outbox_settle(item)
        state = :waiting
        @outbox_lock.synchronize do
          state = item.item_state
          @outbox_items.delete_if { |other| other.equal?(item) } if state == :waiting
        end
        state
      end

      # Another thread told the feed to end (stop!, unsubscribe): refuses new
      # items, fails those that wait (they are not sent) and wakes the
      # feed's thread. That thread still calls {#outbox_end}.
      # @return [nil]
      def outbox_stop
        outbox_shut("the feed was stopped first", false)
      end

      # The connection has ended: as {#outbox_stop}, and closes the Waker.
      # Safe to call twice.
      # @return [nil]
      def outbox_end
        outbox_shut("the connection ended first", true)
      end

      def outbox_shut(reason, last)
        left = Array.new(0) { OutboxItem.new(false, "") }
        @outbox_lock.synchronize do
          @outbox_open = false
          until @outbox_items.empty?
            item = @outbox_items.shift
            item.item_failed!(:closed, reason, :queue, false, 1006)
            left << item
          end
          if last
            @outbox_waker.waker_close
          else
            @outbox_waker.waker_ring
          end
        end
        left.each { |item| item.item_done << true }
        nil
      end
    end
  end
end
