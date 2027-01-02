# cybertrain/rich_text: has_rich_text on Rails' action_text_rich_texts table
# (docs/design.md D168), an optional subsystem. gen requires it at the top
# of a model file that declares `has_rich_text`, so an application without
# one compiles none of it.
#
#   action_text_rich_texts  name, body (HTML), record_type, record_id,
#                           timestamps; one row per record and name
#
# The table is Rails' (`cybertrain generate action_text` writes Rails'
# migration), so a database Rails' Action Text wrote is read as it is.
# The body is the HTML the editor sent (Trix, pinned by the application:
# no JavaScript ships with the framework); it is stored as sent and
# sanitized when it is shown, with Action Text's allowlist (Rails' safe
# list plus figure and figcaption).
#
#   Cybertrain::RichText  one row, or the empty body of a record that has
#                         none yet: a hand-written Model, so a template
#                         prints `<%= post.content %>` as its HTML
#                         (html_output__view) and reads
#                         `post.content.to_plain_text`
#
# What gen writes for `has_rich_text :content` calls RichText.find_for,
# #assign_body__text, #save_for__text and RichText.delete_for; see
# cybertrain/generator/rich_text_emitter.rb.
require "cybertrain/model"
require "cybertrain/db/base"
require "cybertrain/cast"
require "cybertrain/text_helper"

module Cybertrain
  # See the file comment.
  # @api public
  class RichText < Cybertrain::Model
    # The tags shown: Rails' safe list and Action Text's additions.
    ALLOWED_TAGS = (TextHelper::ALLOWED_TAGS + %w[figure figcaption]).freeze
    # The block ends to_plain_text turns into line breaks.
    BLOCK_ENDS = %w[</div> </p> </li> </h1> </h2> </h3> </h4> </h5> </h6> </blockquote> </pre> </figure>].freeze

    def self.table_name = "action_text_rich_texts"
    def self.column_names = ["id", "name", "body", "record_type", "record_id", "created_at", "updated_at"]
    def model_name = "RichText"

    # @return [String] the name of the has_rich_text ("content")
    attr_reader :name
    # @return [String] the record's base model name
    attr_reader :record_type
    # @return [Integer, String]
    attr_reader :record_id
    # @return [String] the HTML as stored (unsanitized)
    attr_reader :body

    def initialize(attrs = {})
      super()
      @name = ""
      @record_type = ""
      @record_id = 0
      @body = ""
      @body_changed = false
      @undo__text = ""
    end

    # The body of `record_type` `record_id`'s `name`: its row, or an empty
    # one (a new record's, or one never written).
    # @param record_type [String]
    # @param record_id [Integer, String]
    # @param name [String]
    # @return [RichText]
    # @api private
    def self.find_for(record_type, record_id, name)
      text = RichText.new(Cybertrain::Model::NO_ATTRIBUTES)
      text.place__text(record_type, record_id, name)
      return text if record_id.to_s == "0" || record_id.to_s == ""

      rows = DB.with do |c|
        c.execute("SELECT id, body FROM action_text_rich_texts WHERE record_type = ? AND record_id = ? AND name = ?",
                  Cast.binds(record_type, record_id.to_s, name))
      end
      unless rows.empty?
        text.loaded__text(Cast.int(rows[0]["id"]), Cast.str(rows[0]["body"]))
      end
      text
    end

    # Deletes the rows of `names` of a record.
    # @param record_type [String]
    # @param record_id [Integer, String]
    # @param names [Array<String>]
    # @return [nil]
    # @api private
    def self.delete_for(record_type, record_id, names)
      return nil if record_id.to_s == "0" || record_id.to_s == ""

      names.each do |name|
        DB.with do |c|
          c.execute("DELETE FROM action_text_rich_texts WHERE record_type = ? AND record_id = ? AND name = ?",
                    Cast.binds(record_type, record_id.to_s, name))
        end
      end
      nil
    end

    # @api private
    def place__text(record_type, record_id, name)
      @record_type = record_type
      @record_id = record_id
      @name = name
      nil
    end

    # @api private
    def loaded__text(id, body)
      set_id(id)
      mark_persisted!
      @body = body
      nil
    end

    # Replaces the body; written at the record's next save.
    # @param html [String]
    # @return [nil]
    # @api private
    def assign_body__text(html)
      @body = html
      @body_changed = true
      nil
    end

    # Whether the body was assigned since it was read or written.
    # @return [Boolean]
    def body_changed? = @body_changed

    # Writes the body assigned, for the record `record_id` (known once the
    # record is saved): an INSERT the first time, an UPDATE after.
    # @param record_type [String]
    # @param record_id [Integer, String]
    # @param tracked [Boolean] whether settle__text is called at the end of
    #   the transaction
    # @return [nil]
    # @api private
    def save_for__text(record_type, record_id, tracked)
      return nil unless @body_changed

      @undo__text = @id == 0 ? "insert" : "update" if tracked && @undo__text == ""
      @record_type = record_type
      @record_id = record_id
      now = Model.now_string
      if @id == 0
        made = DB.with do |c|
          c.execute("INSERT INTO action_text_rich_texts (name, body, record_type, record_id, created_at, updated_at) " \
                    "VALUES (?, ?, ?, ?, ?, ?)", Cast.binds(@name, @body, record_type, record_id.to_s, now, now))
          c.last_insert_id
        end
        set_id(made)
        mark_persisted!
      else
        DB.with do |c|
          c.execute("UPDATE action_text_rich_texts SET body = ?, updated_at = ? WHERE id = ?",
                    Cast.binds(@body, now, @id))
        end
      end
      @body_changed = false
      nil
    end

    # The end of the transaction the record was saved in: after a rollback
    # the body is still to be written.
    # @api private
    def settle__text(committed)
      unless committed || @undo__text == ""
        if @undo__text == "insert"
          set_id(0)
          @persisted = false
        end
        @body_changed = true
      end
      @undo__text = ""
      nil
    end

    # The body sanitized with Action Text's allowlist.
    # @return [String]
    def sanitized_html = TextHelper.sanitize(@body, ALLOWED_TAGS, TextHelper::ALLOWED_ATTRIBUTES)

    # What `<%= post.content %>` prints: the sanitized body in Rails'
    # `<div class="trix-content">` layout, "" when the body is blank.
    # @return [String]
    def to_s
      return "" if blank?

      "<div class=\"trix-content\">\n  #{sanitized_html}\n</div>\n"
    end

    # The text without markup: block ends and `<br>` become line breaks,
    # the common character references are decoded.
    # @return [String]
    def to_plain_text
      html = @body.gsub("<br>", "\n").gsub("<br/>", "\n").gsub("<br />", "\n")
      BLOCK_ENDS.each { |tag| html = html.gsub(tag, "#{tag}\n") }
      text = TextHelper.strip_tags(html)
      text = text.gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&#39;", "'")
      text = text.gsub("&nbsp;", " ").gsub("&amp;", "&")
      text.strip
    end

    # @return [Boolean] whether the body has no text and no markup
    def empty? = @body.strip.empty?

    # @return [Boolean] whether the body has no text (Rails: blank? of
    #   the plain text, so `<div><br></div>` is blank)
    def blank? = to_plain_text.empty?

    # @return [Boolean]
    def present? = !blank?

    # @api private
    def html_output__view? = true

    # @api private
    def html_output__view = to_s

    # What a template reads (Interpreter#model_method).
    def call_view_method(name)
      case name
      when :to_s then to_s
      when :to_plain_text then to_plain_text
      when :body then @body
      when :name then @name
      when :empty? then empty?
      when :blank? then blank?
      when :present? then present?
      else nil
      end
    end

    def attribute_or_method?(name)
      case name
      when :to_s, :to_plain_text, :body, :name, :empty?, :blank?, :present? then true
      else false
      end
    end
  end
end
