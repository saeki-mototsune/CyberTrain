require "json"
require "cybertrain/key"

module Cybertrain
  # Rails-style flash: values set with []= are queued for the NEXT request
  # (SessionStore persists them into the session, then the following
  # request's SessionStore loads them back as "current"); flash.now writes
  # straight into the current values, visible only for this request.
  #
  # {Controller#flash} in an action, `flash` in a template. Keys and values
  # are Strings. A message shows on exactly the next request that is not a
  # static file, then is gone.
  #
  # Unlike Rails, `flash[:notice]` reads only the messages that arrived with
  # this request: a value set with `flash[:notice] = ...` is not readable
  # until the next one ({#discard} makes it one of this request's).
  # @example Before a redirect
  #   flash[:notice] = "Article was successfully created."
  #   redirect_to article_path(@article), status: :see_other
  # @example On the page being rendered now
  #   flash.now[:alert] = "Could not save."
  #   render :new, status: :unprocessable_entity
  # @example One more request, for a page that redirects again
  #   flash.keep
  # @example In the layout
  #   <% if flash[:notice] %><p class="notice"><%= flash[:notice] %></p><% end %>
  # @api public
  class Flash
    include Enumerable

    def initialize
      @current = {}
      @current_order = []
      @queued = {}
      @queued_order = []
    end

    # A message that arrived with this request (or was set with {#now}).
    # @param key [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](key)
      @current[Key.string_of(key)]
    end

    # Queues a message for the next request.
    # @param key [String, Symbol]
    # @param value [Object] stored as `value.to_s`
    # @api public
    def []=(key, value)
      k = Key.string_of(key)
      @queued_order << k unless @queued.key?(k)
      @queued[k] = value.to_s
    end

    # The messages for this request: `flash.now[:alert] = "..."`
    # shows on the page rendered now and is not kept.
    # @return [FlashNow]
    # @api public
    def now
      FlashNow.new(self)
    end

    # @return [Array<String>] the keys of this request's messages, in order
    # @api public
    def keys
      @current_order.dup
    end

    # @return [Boolean] true when this request has no messages
    # @api public
    def empty?
      @current_order.empty?
    end

    # @return [Boolean] whether this request has a message of that name
    # @api public
    def key?(key)
      @current.key?(Key.string_of(key))
    end

    # @return [Hash{String => String}] a copy of this request's messages
    # @api public
    def to_h
      out = { "" => "" }
      out.delete("")
      each { |k, v| out[k] = v }
      out
    end

    # {#to_h}, by its other name.
    # @api public
    def to_hash = to_h

    # `flash[:notice]` and `flash[:alert]`, by name.
    # @return [String, nil]
    # @api public
    def notice = self[:notice]

    # The message under `:alert`.
    # @api public
    def alert = self[:alert]

    # Queues the message as `flash[:notice] = message` does; nil queues none.
    # @api public
    def notice=(message)
      self[:notice] = message unless message.nil?
    end

    # Sets the message under `:alert`.
    # @api public
    def alert=(message)
      self[:alert] = message unless message.nil?
    end

    # Shows a message of this request on the next one too, or all of them
    # without a key. One queued under the same name since is left as it is.
    # @example
    #   flash.keep(:notice)
    # @param key [String, Symbol, nil]
    # @return [Flash] self
    # @api public
    def keep(key = nil)
      names = key.nil? ? @current_order.dup : [Key.string_of(key)]
      names.each { |k| self[k] = @current[k] if @current.key?(k) && !@queued.key?(k) }
      self
    end

    # Keeps a message, or all without a key, from the next request: it is
    # read in this one alone.
    # @param key [String, Symbol, nil]
    # @return [Flash] self
    # @api public
    def discard(key = nil)
      names = key.nil? ? @queued_order.dup : [Key.string_of(key)]
      names.each do |k|
        next unless @queued.key?(k)

        set_now(k, @queued[k])
        @queued.delete(k)
        @queued_order.delete(k)
      end
      self
    end

    # Drops a message, for this request and the next.
    # @param key [String, Symbol]
    # @return [Flash] self
    # @api public
    def delete(key)
      k = Key.string_of(key)
      @current.delete(k)
      @current_order.delete(k)
      @queued.delete(k)
      @queued_order.delete(k)
      self
    end

    # Drops every message, for this request and the next.
    # @return [Flash] self
    # @api public
    def clear
      @current.clear
      @current_order.clear
      @queued.clear
      @queued_order.clear
      self
    end

    # Yields this request's messages in order.
    # @yieldparam key [String]
    # @yieldparam message [String]
    # @api public
    def each
      @current_order.each { |k| yield(k, @current[k]) }
    end

    # Writes straight into the *current* values, bypassing the next-request
    # queue -- used by FlashNow and by .load to seed this request's values
    # from the previous request's queue.
    def set_now(key, value)
      k = Key.string_of(key)
      @current_order << k unless @current.key?(k)
      @current[k] = value.to_s
    end

    # {FlashNow}'s write: this request's alone, also over one queued before it.
    # nil leaves none.
    def show_now(key, value)
      k = Key.string_of(key)
      @queued.delete(k)
      @queued_order.delete(k)
      return set_now(k, value) unless value.nil?

      @current.delete(k)
      @current_order.delete(k)
      nil
    end

    def queued_keys
      @queued_order
    end

    def queued_value(key)
      @queued[key]
    end

    def self.load(session)
      flash = Flash.new
      raw = session.flash_payload
      unless raw.empty?
        begin
          parsed = JSON.parse(raw)
          case parsed
          when Hash
            parsed.each { |k, v| flash.set_now(k.to_s, v.to_s) }
          end
        rescue StandardError
        end
        session.clear_flash!
      end
      flash
    end

    def self.store(flash, session)
      return if flash.queued_keys.empty?

      h = {}
      flash.queued_keys.each { |k| h[k] = flash.queued_value(k) }
      session.flash_payload = JSON.generate(h)
    end
  end

  # What {Flash#now} returns: writes go to the current request only.
  # @api public
  class FlashNow
    def initialize(flash)
      @flash = flash
    end

    # @param key [String, Symbol]
    # @return [String, nil]
    # @api public
    def [](key)
      @flash[Key.string_of(key)]
    end

    # @param key [String, Symbol]
    # @param value [Object] stored as `value.to_s`
    # @api public
    def []=(key, value)
      @flash.show_now(key, value)
    end

    # @return [String, nil]
    # @api public
    def notice = @flash[:notice]

    # The message under `:alert`.
    # @api public
    def alert = @flash[:alert]

    # @api public
    def notice=(message)
      @flash.show_now(:notice, message)
    end

    # Sets the message under `:alert`.
    # @api public
    def alert=(message)
      @flash.show_now(:alert, message)
    end
  end
end
