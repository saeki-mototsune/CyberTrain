# Cybertrain::ReplicaReads -- Rails' database selector (docs/design.md
# D178): a GET or HEAD request runs inside
# `DB.connected_to(role: :reading)`, so its queries read from the replica,
# unless this session wrote less than Config#replica_read_delay seconds
# ago (the replica may not have that write yet: a user who just saved a
# post would not see it). Any other request runs on the primary and
# records the time in the session, as Rails' `last_write` does.
#
# In the stack only with Config#automatic_replica_reads and a connected
# replica (Application#build_stack), inside the session middleware.
require "cybertrain/middleware"
require "cybertrain/clock"
require "cybertrain/db/base"

module Cybertrain
  # See the file comment.
  # @api private
  class ReplicaReads < Middleware
    # The session key holding the last write, in microseconds since the epoch
    # (Session::LAST_WRITE_KEY is the same text: change both).
    SESSION_KEY = "_last_write"

    def initialize(app, delay)
      super(app)
      @delay_micros = (delay * 1_000_000).to_i
    end

    def call(ctx)
      request = ctx.request
      session = ctx.session
      nxt = @app
      if request.get? || request.head?
        last = session.nil? ? "" : session[SESSION_KEY].to_s
        recent = !last.empty? && Clock.now_micros - last.to_i < @delay_micros
        if recent || nxt.nil?
          nxt.call(ctx) unless nxt.nil?
          return nil
        end

        DB.connected_to(role: :reading) { nxt.call(ctx) }
        return nil
      end

      nxt.call(ctx) unless nxt.nil?
      session[SESSION_KEY] = Clock.now_micros.to_s unless session.nil?
      nil
    end
  end
end
