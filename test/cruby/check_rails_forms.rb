require_relative "support/check_app"

# A model written as Rails applications write theirs (ApplicationRecord,
# concerns, closures for callbacks and conditions, custom contexts, aliases,
# scopes, enums and rules of every form), with the controller and the views
# that use it: `cybertrain check` finds nothing to refuse, and still finds a
# misspelt name in each of them.

CheckApp.leave_out "index-foreign-key", "index-uniqueness"

APPLICATION_RECORD = <<~RUBY
  class ApplicationRecord < ActiveRecord::Base
    primary_abstract_class
    include Logged

    alias_attribute :uid, :id
    scope :latest, -> { order(id: :desc) }

    def self.newest_title = latest.first&.title

    def label = "\#{self.class.name} \#{id}"
  end
RUBY
NOTE = <<~RUBY
  class Note < ApplicationRecord
    include Slugged

    SLUGS = %w[a b].freeze

    belongs_to :user, optional: true

    alias_attribute :subject, :title
    attribute :notify, :boolean, default: false
    attribute :labels, default: -> { [] }
    enum :status, %w[draft live].index_by(&:itself), prefix: true, default: :draft
    normalizes :title, with: -> { it.strip }
    store_accessor :settings, :theme, prefix: :ui

    validates :subject, presence: true, length: { maximum: 80 }, uniqueness: { scope: :user_id, allow_nil: true }
    validates_presence_of :slug, on: :publish, if: %i[subject? status_live?]
    validates_each(:slug) { |note, attr, value| note.errors.add(attr, :invalid) if value == "x" }
    validate :check_title, on: %i[publish update]
    validate { errors.add(:base, :blank) if labels.include?("bad") }
    with_options unless: -> { slug.nil? } do
      validates :slug, format: /\\A[a-z]+\\z/
      before_save { self.slug = slug.downcase }
    end

    before_validation -> { self.slug ||= subject.to_s.parameterize }, on: :publish
    around_save do |_note, block|
      log_it "saving"
      block.call
    end
    after_commit(on: %i[create update]) { log_it(title) }
    after_create_commit :log_all, unless: -> { theme? }
    after_initialize { self.labels ||= [] }
    after_destroy { |note| note.log_it(note.label) }
    before_destroy(prepend: true) { throw :abort if status_live? }

    scope :of, ->(user) { where(user: user) if user }
    scope :searched, lambda { |words|
      words.present? ? where("title LIKE ?", "%\#{sanitize_sql_like(words)}%") : all
    }
    scope :published, -> { status_live.where.not(published_at: nil).order(published_at: :desc) }
    scope :mine, ->(user = Current.user) { of(user).published }
    scope :slugged, -> { where(slug: SLUGS) }
    scope :named, ->(name) { find_by(subject: name) }

    generates_token_for(:share, expires_in: 60) { subject }

    class << self
      def build_for(user) = new(user_id: user.id, subject: "x")
      def ordered = latest
    end

    def theme? = ui_theme.to_s != ""

    private

    def log_all = log_it("all")

    def check_title
      errors.add(:title, :too_long, count: 1) if title.to_s.size > 70
    end
  end
RUBY
CONTROLLER = <<~RUBY
  class NotesController < ApplicationController
    before_action :set_note, only: %i[show edit update destroy]

    def index
      @notes = Note.latest.of(Current.user).searched(params[:q]).where(subject: "x").order(:subject).to_a
      @newest = Note.newest_title
      @count = Note.published.where(status: :live).count
      @named = Note.named("x").order("subject DESC").to_a
    end

    def show; end

    def new
      @note = Note.new
    end

    def edit; end

    def create
      @note = Note.build_for(User.first)
      @note.assign_attributes(note_params)
      if @note.save(context: :publish)
        redirect_to note_path(@note), notice: @note.label
      elsif @note.valid?(:publish)
        render :edit, status: 422
      else
        render :new, status: 422
      end
    end

    def update
      if @note.update(note_params)
        redirect_to note_path(@note)
      else
        render :edit, status: 422
      end
    end

    def destroy
      @note.destroy
      redirect_to notes_path
    end

    private

    def set_note
      @note = Note.by_slug(params[:id])
    end

    def note_params = params.require(:note).permit(:subject, :slug, :notify, :status, :ui_theme)
  end
RUBY
FORMS = {
  "db/schema.rb" => ["  s.add_index", <<~RUBY.gsub(/^(?=.)/, "  ").chomp],
    s.create_table "notes" do |t|
      t.string "title"
      t.string "slug"
      t.string "status", default: "'draft'"
      t.json "settings"
      t.references :user, null: true, foreign_key: true
      t.datetime "published_at"
      t.timestamps
    end
    s.add_index
  RUBY
  "app/models/application_record.rb" => APPLICATION_RECORD,
  "app/models/note.rb" => NOTE,
  "app/models/concerns/logged.rb" => <<~RUBY,
    module Logged
      extend ActiveSupport::Concern

      included do
        before_save { log_it("s") }
        scope :numbered, -> { where.not(id: nil) }
      end

      def log_it(text) = text
    end
  RUBY
  "app/models/concerns/slugged.rb" => <<~RUBY,
    module Slugged
      extend ActiveSupport::Concern

      included do
        validates :slug, uniqueness: true, allow_nil: true, if: -> { sluggable? }
        after_save :noted, if: :saved_change_to_slug?
      end

      class_methods do
        def by_slug(slug) = numbered.find_by!(slug: slug)
      end

      def sluggable? = slug != ""

      private def noted = nil
    end
  RUBY
  "config/routes.rb" => ["  root ", "  resources :notes\n  root "],
  "app/controllers/notes_controller.rb" => CONTROLLER,
  "app/views/notes/_form.html.erb" => <<~ERB,
    <%= form_with model: note do |f| %>
      <%= f.text_field :subject %>
      <%= f.check_box :notify %>
      <%= f.text_field :ui_theme %>
      <%= f.text_field :slug %>
      <%= f.text_field :status %>
    <% end %>
  ERB
  "app/views/notes/new.html.erb" => "<%= render \"form\", note: @note %>\n",
  "app/views/notes/edit.html.erb" => "<%= render \"form\", note: @note %>\n",
  "app/views/notes/show.html.erb" => "<h1><%= @note.subject %></h1><%= @note.label %> <%= @note.ui_theme %>" \
                                     "<% if @note.status_live? %><%= @note.uid %><% end %><%= @note.notify %>\n",
  "app/views/notes/index.html.erb" => "<%= @newest %><%= @count %><%= @named.size %>" \
                                      "<% @notes.each do |note| %><%= note.subject %><% end %>\n"
}.freeze

# The findings with `text` of a file replaced by `wrong`.
def misspelt(file, text, wrong)
  given = FORMS[file]
  raise "#{text} is not in #{file}" unless given.include?(text)

  CheckApp.of("blog", FORMS.merge(file => given.sub(text) { wrong })).findings.grep_v(/\Anot run/)
end

test "silent: a model in Rails' forms, its controller and its views" do
  app = CheckApp.of("blog", FORMS)
  assert_equal [], app.findings
end

# Class methods in `module ClassMethods`: Rails' older form of
# `class_methods do`.
FOUND = <<~RUBY
  module Found
    extend ActiveSupport::Concern

    module ClassMethods
      def from_slug(slug) = numbered.find_by!(slug: slug)
    end
  end
RUBY
# The hook from before ActiveSupport::Concern.
HOOKED = <<~RUBY
  module Found
    def self.included(base)
      base.extend(ClassMethods)
      base.class_eval do
        after_save { log_it("found") }
      end
    end

    module ClassMethods
      def from_slug(slug) = numbered.find_by!(slug: slug)
    end
  end
RUBY

# The findings when Note includes a concern Found of this text and the
# controller calls this class method of it.
def with_class_methods(concern, called)
  CheckApp.of("blog", FORMS.merge(
                        "app/models/concerns/found.rb" => concern,
                        "app/models/note.rb" => NOTE.sub("include Slugged\n", "include Slugged, Found\n"),
                        "app/controllers/notes_controller.rb" => CONTROLLER.sub("Note.by_slug(", "Note.#{called}(")
                      )).findings.grep_v(/\Anot run/)
end

test "class methods in a concern's ClassMethods" do
  assert_equal [], with_class_methods(FOUND, "from_slug")
  assert_equal [], with_class_methods(HOOKED, "from_slug")
  assert_equal ["app/controllers/notes_controller.rb:47 error model-undefined-method: " \
                "Note has no class method \"from_slgu\""], with_class_methods(FOUND, "from_slgu")
end

test "a misspelt name in a query, a controller or a view" do
  controller = "app/controllers/notes_controller.rb"
  no_column = "#{controller}:5 error model-unknown-column: Note has no column \"subjcet\""
  assert_equal [no_column], misspelt(controller, "where(subject:", "where(subjcet:")
  assert_equal [no_column], misspelt(controller, "order(:subject)", "order(:subjcet)")
  assert_equal ["#{controller}:5 error model-undefined-method: a relation of Note has no method \"serched\""],
               misspelt(controller, "searched(", "serched(")
  assert_equal ["#{controller}:7 error query-unsupported: \"lvie\" is no value of the enum status (draft, live)"],
               misspelt(controller, "status: :live", "status: :lvie")
  assert_equal ["#{controller}:6 error model-undefined-method: Note has no class method \"newest_titl\""],
               misspelt(controller, "newest_title", "newest_titl")
  assert_equal ["app/views/notes/show.html.erb:1 error template-unknown-method: " \
                "Note has no column, association or method \"subjcet\""],
               misspelt("app/views/notes/show.html.erb", "note.subject", "note.subjcet")
end

test "a misspelt name in a callback, a condition, a rule or a scope" do
  note = "app/models/note.rb"
  [["log_it(title)", "log_it(titel)", "Note has no method \"titel\""],
   ["if status_live? }", "if status_liv? }", "Note has no method \"status_liv?\""],
   ["slug.nil? }", "slgu.nil? }", "Note has no method \"slgu\""],
   ["-> { theme? }", "-> { teme? }", "Note has no method \"teme?\""],
   ["labels.include?", "lables.include?", "Note has no method \"lables\""],
   ["of(user).published", "of(user).publshed", "a relation of Note has no method \"publshed\""],
   ["sanitize_sql_like(", "sanitise_sql_like(", "a relation of Note has no method \"sanitise_sql_like\""]]
    .each do |text, wrong, message|
      line = NOTE.lines.index { |each| each.include?(text) } + 1
      assert_equal ["#{note}:#{line} error model-undefined-method: #{message}"], misspelt(note, text, wrong)
    end
  assert_equal ["#{note}:31 error gen-refused: after_create_commit: :log_al names no method of Note: define it in " \
                "./app/models/note.rb (the generated run_callback calls it)"], misspelt(note, ":log_all", ":log_al")
  assert_equal ["#{note}:16 error gen-refused: validates :slgu: Note has no attribute, association or method of this " \
                "name: add the column with a migration, declare it with attribute :slgu, :string, or define it in ./#{note}"],
               misspelt(note, "validates_presence_of :slug", "validates_presence_of :slgu")
end

test "a misspelt name on the record a rule, a condition or a callback is given" do
  note = "app/models/note.rb"
  line = NOTE.lines.index { |each| each.include?("before_save { self.slug") } + 1
  ["validates :title, length: { maximum: ->(note) { note.titel } }",
   "validates :title, presence: { message: ->(note, _data) { note.titel }, if: :theme? }",
   "validates :title, presence: true, if: ->(note) { note.titel }",
   "validate { |note| note.titel }",
   "around_save { |note, block| block.call(note.titel) }",
   "before_save ->(note) { note.titel }"].each do |wrong|
    assert_equal ["#{note}:#{line} error model-undefined-method: Note has no method \"titel\""],
                 misspelt(note, "before_save { self.slug = slug.downcase }", wrong)
    assert_equal [], misspelt(note, "before_save { self.slug = slug.downcase }", wrong.sub("titel", "title"))
  end
end

test "a misspelt name in the closures of an abstract class" do
  # The blog has more models below it than Types::MOST; the first is named.
  record = "app/models/application_record.rb"
  scope = "scope :latest, -> { order(id: :desc) }"
  [["-> { order(", "-> { ordr(", 6, "a relation of AgentEvent has no method \"ordr\""],
   [scope, "#{scope}\n  before_save { labl }", 7, "AgentEvent has no method \"labl\""],
   [scope, "#{scope}\n  before_save { |r| r.labl }", 7, "AgentEvent has no method \"labl\""]]
    .each do |text, wrong, line, message|
      assert_equal ["#{record}:#{line} error model-undefined-method: #{message}"], misspelt(record, text, wrong)
    end
  # One of the models has it.
  assert_equal [], misspelt(record, scope, "#{scope}\n  before_save { |r| r.slug }")
end

Cybertrain::Test.run!
