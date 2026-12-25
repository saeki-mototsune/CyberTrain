# `cybertrain generate agent_tokens`: access tokens with which a program
# acts for a user of the application (`agent:` in config/routes.rb), on top
# of `generate authentication`:
#
#   db/migrate/*_create_agent_tokens.rb, *_create_agent_events.rb
#   app/models/agent_token.rb    issue and grant_for: the digest is stored,
#                                the token is shown once
#   app/models/agent_event.rb    the log of what programs did
#   app/controllers/agent_tokens_controller.rb,
#   app/views/agent_tokens/index.html.erb
#                                /account/agent_tokens: the signed-in user's
#                                tokens, a new one (with the password), revoke
#   lib/tasks/agent_token.rake   agent_token:issue, :list, :revoke, :prune
#   test/models/agent_token_test.rb, agent_event_test.rb,
#   test/controllers/agent_tokens_controller_test.rb,
#   test/integration/agent_identity_test.rb, test/tasks/agent_token_test.rb
#
# and these edits: the lines of AgentTokenEdits in the files `generate
# authentication` wrote, the page's routes in config/routes.rb, and
# `require "cybertrain/agent"` in bin/<app>.rb and bin/db.rb (the models
# name Agent::Grant).
#
# As with `generate authentication`, a file is written once and an edit
# made once, so a second run changes nothing; a file that exists with other
# content is left alone and its diff printed, or overwritten with --force.
# app/models/user.rb and the Authentication concern need their lines: when
# one is not there, or has no place for them, the diff of the file as
# `generate authentication` writes it is printed and the command exits with
# 1. The account page's link is left out with a note.
#
# The texts are in the bundled dictionaries (cybertrain/locales/*.yml).
require "cybertrain/cli/templates"
require "cybertrain/cli/scaffold"
require "cybertrain/cli/build"
require "cybertrain/cli/line_diff"
require "cybertrain/cli/authentication"
require "cybertrain/cli/agent_token_edits"
require "cybertrain/cli/agent_tokens_tests"
require "cybertrain/generator/dialect"

module Cybertrain
  module CLI
    module AgentTokens
      USAGE = "usage: cybertrain generate agent_tokens [--force]"
      REQUIRE = "cybertrain/agent"
      ROUTE_MARK = "/account/agent_tokens"
      ROUTES = "get \"/account/agent_tokens\", to: \"agent_tokens#index\", as: \"account_agent_tokens\"\n" \
               "post \"/account/agent_tokens\", to: \"agent_tokens#create\"\n" \
               "delete \"/account/agent_tokens/:id\", to: \"agent_tokens#destroy\", as: \"account_agent_token\"\n"
      AGENT_METHODS = %w[agent_request? agent_user_id].freeze
      BLOCKED_NOTE = "the place for these lines is gone: add them by hand " \
                     "(the diff is of the file as generate authentication writes it)"
      MISSING_NOTE = "there is no such file: add these lines where its code is " \
                     "(the diff is of the file as generate authentication writes it)"

      # What generate_agent_tokens did: `files` as `generate authentication`
      # reports it, and the paths of the edits it could not make (`blocked`,
      # their diffs in files.manual).
      class Outcome
        # @return [Authentication::GenerateResult]
        attr_reader :files
        # @return [Array<String>]
        attr_reader :blocked

        def initialize(files, blocked)
          @files = files
          @blocked = blocked
        end
      end

      # Raises InvalidArgument, before anything is written, for a tree
      # `generate authentication` has not run over.
      def self.generate_agent_tokens(root, force = false)
        routes_path = Scaffold.require_routes!(root)
        app = Build.app_name(root)
        raise InvalidArgument, "#{root}/spin.toml has no [package] name: run this inside a cybertrain app" if app == ""

        bin_path = File.join(root, "bin/#{app}.rb")
        raise InvalidArgument, "#{bin_path} not found: run this inside a cybertrain app" unless File.exist?(bin_path)

        require_authentication!(root)
        refuse_own_agent_methods!(root)
        confirmable = confirmable?(root)

        outcome = Outcome.new(no_files, Array.new(0) { "" })
        write_migrations(outcome.files, root)
        files = [
          [AgentTokenEdits::TOKEN_MODEL, token_model(confirmable)],
          ["app/models/agent_event.rb", event_model],
          ["app/controllers/agent_tokens_controller.rb", controller],
          ["app/views/agent_tokens/index.html.erb", index_view],
          ["lib/tasks/agent_token.rake", tasks(app)],
          ["test/models/agent_token_test.rb", token_model_test(confirmable)],
          ["test/models/agent_event_test.rb", event_model_test],
          ["test/controllers/agent_tokens_controller_test.rb", controller_test],
          ["test/integration/agent_identity_test.rb", identity_test(confirmable)],
          ["test/tasks/agent_token_test.rb", tasks_test]
        ]
        files.each { |file| Authentication.record_file(outcome.files, root, file[0], file[1], force) }
        AgentTokenEdits::EDITED_FILES.each { |path| edit_file(outcome, root, path, app, confirmable) }
        add_routes(routes_path)
        Templates.add_requires(root, [REQUIRE])
        outcome
      end

      # A GenerateResult with nothing in it yet.
      def self.no_files
        Authentication::GenerateResult.new(Array.new(0) { "" }, Array.new(0) { "" }, Array.new(0) { "" },
                                           Array.new(0) { "" })
      end

      def self.write_migrations(files, root)
        tokens = Scaffold.migration_file(root, "_create_agent_tokens.rb")
        Authentication.record_migration(files, root, tokens, tokens_migration)
        events = Scaffold.migration_file(root, "_create_agent_events.rb")
        Authentication.record_migration(files, root, events, events_migration)
        nil
      end

      # What the tokens stand on: a controller that includes the
      # Authentication concern.
      def self.require_authentication!(root)
        path = File.join(root, "app/controllers/application_controller.rb")
        return nil if File.exist?(path) && Authentication.included?(File.read(path))

        raise InvalidArgument, "#{path} has no `#{Authentication::INCLUDE_LINE}` line: " \
                               "run cybertrain generate authentication first"
      end

      # The framework's methods of a controller that the concern's lines call:
      # one of the application's under the same name would answer in its place,
      # and a program would be taken for somebody else or for nobody.
      def self.refuse_own_agent_methods!(root)
        Dir.glob(File.join(root, "app/controllers/**/*.rb")).sort.each do |path|
          number = 0
          File.read(path).each_line do |line|
            number += 1
            AGENT_METHODS.each do |name|
              next unless defines?(line.strip, name)

              raise InvalidArgument, "#{path}:#{number} defines #{name}, which the framework's controllers have " \
                                     "for requests with an access token: rename it, then run this again"
            end
          end
        end
        nil
      end

      # Whether a line of Ruby defines the instance method: a `def`, alone or
      # after `private`, or an attr_reader.
      def self.defines?(line, name)
        code = line
        ["private ", "protected ", "public "].each { |word| code = code.delete_prefix(word).lstrip }
        if code.start_with?("def ")
          rest = code[4, code.size - 4].to_s.lstrip
          return false unless rest.start_with?(name)

          after = rest[name.size, 1].to_s
          return after == "" || " (;#".include?(after)
        end
        # `attr_reader(:x) # why` reads as `attr_reader :x`.
        code = code.split("#")[0].to_s.tr("()", "  ")
        return false unless code.start_with?("attr_reader ") || code.start_with?("attr_accessor ")

        code.split(",").any? { |part| part.strip.end_with?(":#{name}") }
      end

      # Whether the application asks users to confirm their address
      # (`generate authentication --confirmable`): its user model says so, or
      # its confirmations controller when the model is not there.
      def self.confirmable?(root)
        model = File.join(root, AgentTokenEdits::USER_MODEL)
        return File.exist?(File.join(root, "app/controllers/confirmations_controller.rb")) unless File.exist?(model)

        !File.read(model).index("def confirmed?").nil?
      end

      # AgentTokenEdits' lines in the application's file, once.
      def self.edit_file(outcome, root, path, app, confirmable)
        full = File.join(root, path)
        there = File.exist?(full)
        source = there ? LineDiff.as_utf8(File.read(full)) : ""
        edited = there ? AgentTokenEdits.edit(path, source) : ""
        if there && !edited.empty? && edited == source
          puts "identical #{path} (agent tokens)"
        elsif !edited.empty?
          File.write(full, edited)
          puts "insert #{path} (agent tokens)"
        elsif AgentTokenEdits::REQUIRED_FILES.include?(path)
          puts "manual  #{path} (diff below)"
          standard = standard_text(root, path, app, confirmable)
          wanted = AgentTokenEdits.edit(path, standard)
          note = there ? BLOCKED_NOTE : MISSING_NOTE
          outcome.files.manual << Authentication.manual_change(path, standard, wanted, note)
          outcome.blocked << path
        elsif path == AgentTokenEdits::ACCOUNT_VIEW
          puts "skip #{path} (no place for the link to /account/agent_tokens): " \
               "add #{AgentTokenEdits::ACCOUNT_VIEW_LINK} to a page"
        end
        nil
      end

      # The file as `generate authentication` writes it for this application,
      # which a diff is made of when the application's own has no place for
      # the lines.
      def self.standard_text(root, path, app, confirmable)
        return Authentication.authentication_concern(app, confirmable) if path == AgentTokenEdits::CONCERN

        adapter = Gen::Dialect.in_source(File.read(File.join(root, "bin/#{app}.rb")))
        Authentication.user_model(app, confirmable, adapter)
      end

      # The page's routes, once: right after the draw line, where no block or
      # statement of the application's can be open and no route of its own
      # comes first.
      def self.add_routes(path)
        source = File.read(path)
        if routes_drawn?(source)
          puts "identical route #{ROUTE_MARK}"
          return false
        end

        File.write(path, SourceEdit.insert_after_line(source, Scaffold::DRAW_LINE, SourceEdit.indent(ROUTES)))
        puts "route #{ROUTE_MARK}"
        true
      end

      # Whether a line of source that is no comment has the page's path.
      def self.routes_drawn?(source)
        source.each_line { |line| return true if !line.strip.start_with?("#") && !line.index(ROUTE_MARK).nil? }
        false
      end

      # ---- the migrations -----------------------------------------------

      def self.tokens_migration
        <<~RUBY
          class CreateAgentTokens < Cybertrain::Migration::Base
            def change
              create_table "agent_tokens" do |t|
                # A deleted user's tokens go with the user.
                t.references :user, on_delete: :cascade
                t.string "name", null: false
                t.string "token_digest", null: false
                t.string "token_prefix", null: false
                t.datetime "expires_at", null: false
                t.datetime "last_used_at"
                t.timestamps
              end
              add_index "agent_tokens", ["token_digest"], unique: true
            end
          end
        RUBY
      end

      def self.events_migration
        <<~RUBY
          class CreateAgentEvents < Cybertrain::Migration::Base
            def change
              # No foreign keys: a line stays when its token or user is deleted.
              create_table "agent_events" do |t|
                t.integer "agent_token_id", null: false
                t.string "token_name", null: false
                t.integer "user_id", null: false
                t.string "tool_name", null: false
                t.string "tool_route", null: false
                t.string "record_key", null: false
                t.text "argument_names", null: false
                t.string "result", null: false
                t.integer "status", null: false
                t.string "request_id", null: false
                t.string "ip_address", null: false
                t.datetime "finished_at"
                t.timestamps
              end
              add_index "agent_events", ["created_at"]
            end
          end
        RUBY
      end

      # ---- the models ---------------------------------------------------

      # With `confirmable` a user whose address is not confirmed has no
      # working token.
      def self.token_model(confirmable = false)
        text = <<~'RUBY'
          # A token with which a program acts for its user (cybertrain generate
          # agent_tokens): sent as `Authorization: Bearer ctat_...`, it opens the
          # routes config/routes.rb marks `agent:`, and every before_action judges
          # the program as it judges the user (the Authentication concern's
          # resume_agent). Only the token's SHA-256 digest is stored, so the token
          # is shown once, when it is issued. Columns, the Cybertrain::Model
          # superclass and `user` (from the user_id foreign key) come from
          # gen/models/agent_token.rb.
          #
          # Written by the generator; it is yours to change.
          class AgentToken
            # Every token starts with it: what tells one from another service's
            # bearer token, for the application and for a scanner of leaked secrets.
            PREFIX = "ctat_"
            SECRET_LENGTH = 32
            # The days a token works for that the page offers.
            DAY_CHOICES = [30, 90, 365].freeze
            DEFAULT_DAYS = 90

            validates :name, presence: true, length: { maximum: 100 }

            # Issues a token to user: [record, token]. The token is "" when the
            # record is not valid (see its errors), and cannot be read again later.
            def self.issue(user, name, days = DEFAULT_DAYS)
              secret = Cybertrain::Crypto.base58(SECRET_LENGTH)
              raw = "#{PREFIX}#{secret}"
              record = AgentToken.new(
                user_id: user.id, name: name.to_s.strip, token_digest: AgentToken.digest_of(raw),
                token_prefix: raw[0, PREFIX.size + 4].to_s, expires_at: Time.current + days * 86_400
              )
              saved = record.save
              [record, saved ? raw : ""]
            end

            # Whom the token acts for: nil when there is no such token (or not any
            # more), when it has expired, or when its user is gone@OR_UNCONFIRMED@.
            # Its last use is written at most once a minute.
            def self.grant_for(raw)
              return nil unless raw.start_with?(PREFIX) && raw.bytesize == PREFIX.size + SECRET_LENGTH

              found = AgentToken.find_by(token_digest: AgentToken.digest_of(raw))
              return nil if found.nil? || found.expired?

              user = User.find_by(id: found.user_id)
              return nil if @REFUSED@

              used = found.last_used_at
              now = Time.current
              found.update_columns(last_used_at: now) if used.nil? || now.to_i - used.to_i >= 60
              Cybertrain::Agent::Grant.new(found.id, found.user_id, found.name)
            end

            # What token_digest holds of a token.
            def self.digest_of(raw) = Digest::SHA256.hexdigest(raw)

            def expired?
              ends = expires_at
              ends.nil? || ends <= Time.current
            end
          end
        RUBY
        text = text.sub("@OR_UNCONFIRMED@", confirmable ? " or\n  # has not confirmed the address yet" : "")
        text.sub("@REFUSED@", confirmable ? "user.nil? || !user.confirmed?" : "user.nil?")
      end

      def self.event_model
        <<~'RUBY'
          # The log of what programs did with a token (cybertrain generate
          # agent_tokens): a line per call, written before the action runs and
          # completed after it, refused calls too. It holds the names of the
          # arguments a program sent, never their values, which may be personal
          # data. A line outlives its token and its user; `agent_token:prune DAYS`
          # deletes old ones. Columns and the Cybertrain::Model superclass come from
          # gen/models/agent_event.rb.
          #
          # Written by the generator; it is yours to change.
          class AgentEvent
            # What a string column holds of a text the caller had a hand in: MySQL
            # refuses a longer one.
            TEXT_LIMIT = 255
            NAMES_LIMIT = 5000

            # Writes the line of a call about to run (a Cybertrain::Agent::Entry)
            # and answers its id. A line that cannot be written raises, and then the
            # call does not run.
            def self.start(entry)
              line = AgentEvent.create!(
                agent_token_id: entry.agent_token_id, token_name: AgentEvent.limited(entry.agent_token_name),
                user_id: entry.agent_user_id, tool_name: AgentEvent.limited(entry.agent_tool),
                tool_route: AgentEvent.limited(entry.agent_route),
                record_key: AgentEvent.limited(entry.agent_record_id),
                argument_names: entry.agent_arguments[0, NAMES_LIMIT].to_s,
                result: AgentEvent.limited(entry.agent_result), status: entry.agent_status, request_id: AgentEvent.limited(entry.agent_request_id),
                ip_address: AgentEvent.limited(entry.agent_client_ip)
              )
              line.id
            end

            # Completes the line: what became of the call, and the record's id, which
            # a create has only now.
            def self.finish(id, entry)
              AgentEvent.where(id: id).update_all(
                record_key: AgentEvent.limited(entry.agent_record_id), result: AgentEvent.limited(entry.agent_result),
                status: entry.agent_status, finished_at: Time.current
              )
              nil
            end

            def self.limited(text) = text[0, TEXT_LIMIT].to_s
          end
        RUBY
      end

      # ---- the page -----------------------------------------------------

      def self.controller
        <<~'RUBY'
          # The signed-in user's agent tokens (cybertrain generate agent_tokens): the
          # list, a new token, only with the current password, and revoking one. Its
          # routes have no `agent:`, so a program cannot issue itself a token.
          #
          # Written by the generator; it is yours to change.
          class AgentTokensController < ApplicationController
            GUESSES = 10
            GUESS_WINDOW = 3 * 60

            # Ten attempts per client address every three minutes, and ten per user,
            # counted with those on the account page (limit_password_guesses).
            rate_limit to: GUESSES, within: GUESS_WINDOW, only: [:create], with: :rate_limited
            before_action :limit_password_guesses, only: [:create]

            # GET /account/agent_tokens
            def index
              @agent_token = AgentToken.new
              show_tokens(AgentToken::DEFAULT_DAYS, "")
            end

            # POST /account/agent_tokens
            # The answer itself shows the new token, once: a redirect would have to
            # carry it, in a cookie or an address. Nothing may keep the page.
            def create
              response.set_header("Cache-Control", "no-store")
              fields = params.expect(agent_token: [:name, :days, :current_password])
              asked = fields["days"].to_i
              days = AgentToken::DAY_CHOICES.include?(asked) ? asked : AgentToken::DEFAULT_DAYS
              @agent_token = AgentToken.new(name: fields["name"].to_s)
              user = User.find(@current_user.id)
              digest = user.password_digest
              if user.authenticate(fields["current_password"].to_s)
                # authenticate may have saved a new hash of the same password: this
                # browser's key follows it, or the browser would be signed out.
                verified = user.password_digest
                session[:password_key] = Cybertrain::Password.session_key(verified) if verified != digest
                raw = issue_token(user, verified, @agent_token.name, days)
                if raw.empty?
                  flash.now[:alert] = t(".wrong_password") if @agent_token.errors.empty?
                  show_tokens(days, "")
                  render :index, status: :unprocessable_entity
                else
                  @agent_token = AgentToken.new
                  show_tokens(AgentToken::DEFAULT_DAYS, raw)
                  render :index, status: :created
                end
              else
                flash.now[:alert] = t(".wrong_password")
                show_tokens(days, "")
                render :index, status: :unprocessable_entity
              end
            end

            # DELETE /account/agent_tokens/:id
            # No password: revoking only takes access away.
            def destroy
              AgentToken.where(user_id: @current_user.id).find(params[:id]).destroy
              flash[:notice] = t(".revoked")
              redirect_to account_agent_tokens_path, status: :see_other
            end

            private

            # What the page shows: the tokens, the form's days, and the token just
            # issued ("" for none).
            def show_tokens(days, raw)
              @agent_tokens = AgentToken.where(user_id: @current_user.id).order(id: :desc).to_a
              @days = days
              @raw_token = raw
              nil
            end

            # Issues the token only while the row still holds the password just
            # verified, in one transaction (as User#save_unless_password_changed): a
            # password reset at the same moment either waits and revokes this token
            # too, or comes first and nothing is issued. "" when nothing was;
            # @agent_token then has the errors, if it was not valid.
            def issue_token(user, verified, name, days)
              raw = ""
              User.transaction do |c|
                if User.where(id: user.id, password_digest: verified).update_all(password_digest: verified) == 1
                  issued = AgentToken.issue(user, name, days)
                  raw = issued[1].to_s
                end
              end
              @agent_token.valid? if raw.empty?
              raw
            end

            # Counts this attempt in the row AccountsController's rate_limit named
            # "user" keeps for the user (Cybertrain::RateLimit says how its key is
            # made), so that whoever holds the user's browser guesses the password
            # no more often on two pages than on one. Give both the same window.
            def limit_password_guesses
              window = Cybertrain::Cache.now / GUESS_WINDOW
              key = "rate-limit:accounts:user:#{@current_user.id}:#{window}"
              rate_limited if Cybertrain::Cache.increment(key, expires_in: GUESS_WINDOW) > GUESSES
              nil
            end

            # What a client past the rate limit gets (the key is create's).
            def rate_limited
              flash[:alert] = t("agent_tokens.create.rate_limited")
              redirect_to account_agent_tokens_path, status: :see_other
              nil
            end
          end
        RUBY
      end

      # The form leaves Turbo out: Turbo shows no answer to a form but a
      # redirect or an error, and the token is in the answer. The token's
      # element is temporary, so Turbo's copy of the page does not keep it.
      def self.index_view
        <<~'ERB'
          <h1><%= t(".title") %></h1>

          <p><%= t(".intro") %></p>

          <% unless @raw_token.empty? %>
            <div class="agent-token" data-turbo-temporary>
              <p><%= t(".shown_once") %></p>
              <p><code><%= @raw_token %></code></p>
            </div>
          <% end %>

          <% if @agent_tokens.empty? %>
            <p><%= t(".none") %></p>
          <% else %>
            <table>
              <thead>
                <tr>
                  <th><%= t("activerecord.attributes.agent_token.name") %></th>
                  <th><%= t(".token") %></th>
                  <th><%= t(".expires_at") %></th>
                  <th><%= t(".last_used_at") %></th>
                  <th></th>
                </tr>
              </thead>
              <tbody>
                <% @agent_tokens.each do |token| %>
                  <tr>
                    <td><%= token.name %></td>
                    <td><code><%= token.token_prefix %>...</code></td>
                    <td>
                      <%= l(token.expires_at, format: :long) %>
                      <% if token.expired? %><%= t(".expired") %><% end %>
                    </td>
                    <td>
                      <% if token.last_used_at %>
                        <%= l(token.last_used_at, format: :long) %>
                      <% else %>
                        <%= t(".never") %>
                      <% end %>
                    </td>
                    <td><%= button_to t(".revoke"), account_agent_token_path(token), method: :delete %></td>
                  </tr>
                <% end %>
              </tbody>
            </table>
          <% end %>

          <h2><%= t(".new") %></h2>

          <%= form_with(model: @agent_token, url: account_agent_tokens_path, data: { turbo: false }) do |f| %>
            <% if @agent_token.errors.any? %>
              <div id="error_explanation">
                <h2><%= t("errors.template.header", count: @agent_token.errors.count, model: t(".model")) %></h2>
                <ul>
                  <% @agent_token.errors.full_messages.each do |message| %>
                    <li><%= message %></li>
                  <% end %>
                </ul>
              </div>
            <% end %>

            <div class="field">
              <%= f.label :name %>
              <%= f.text_field :name, required: true, maxlength: 100 %>
              <p class="hint"><%= t(".name_hint") %></p>
            </div>

            <div class="field">
              <%= f.label :days, t(".days") %>
              <%= f.select :days, [[t(".days_30"), 30], [t(".days_90"), 90], [t(".days_365"), 365]], selected: @days %>
            </div>

            <div class="field">
              <%= f.label :current_password, t("activerecord.attributes.user.current_password") %>
              <%= f.password_field :current_password, autocomplete: "current-password", required: true %>
            </div>

            <div class="actions">
              <%= f.submit t(".submit") %>
            </div>
          <% end %>

          <p><%= link_to t(".back"), edit_account_path %></p>
        ERB
      end

      # ---- the command --------------------------------------------------

      def self.tasks(app)
        <<~'RUBY'.gsub("@APP@", app)
          # Agent tokens from the server's shell (cybertrain generate agent_tokens),
          # without the owner's password: whoever may run this has the database.
          #
          #   ./@APP@ agent_token:issue ann@example.com "nightly report" 30
          #   ./@APP@ agent_token:list ann@example.com
          #   ./@APP@ agent_token:revoke 12
          #   ./@APP@ agent_token:prune 180
          #
          # Written by the generator; it is yours to change.
          module AgentTokenCommand
            MAX_DAYS = 3650

            # `agent_token:issue EMAIL NAME [DAYS]`: the token is the last line
            # printed, and is never printed again. The exit status.
            def self.issue_token(email, name, given_days, extras)
              if email.nil? || name.nil? || !extras.empty?
                puts "usage: ./@APP@ agent_token:issue EMAIL NAME [DAYS]"
                return 1
              end
              days = given_days.nil? ? AgentToken::DEFAULT_DAYS : AgentTokenCommand.days_from(given_days)
              if days < 1
                puts "error: DAYS is a number from 1 to #{MAX_DAYS}"
                return 1
              end
              user = AgentTokenCommand.user_with(email)
              return 1 if user.nil?

              issued = AgentToken.issue(user, name, days)
              raw = issued[1].to_s
              if raw.empty?
                checked = AgentToken.new(name: name.strip)
                checked.valid?
                checked.errors.full_messages.each { |message| puts "error: #{message}" }
                return 1
              end
              puts "issued to #{user.email_address} for #{days} days; it is not shown again:"
              puts raw
              0
            end

            # `agent_token:list EMAIL`: a line per token, the newest first.
            def self.list_tokens(email, extras)
              if email.nil? || !extras.empty?
                puts "usage: ./@APP@ agent_token:list EMAIL"
                return 1
              end
              user = AgentTokenCommand.user_with(email)
              return 1 if user.nil?

              AgentToken.where(user_id: user.id).order(id: :desc).to_a.each do |token|
                puts AgentTokenCommand.line_of(token)
              end
              0
            end

            # "12 ctat_9Qz4... expires 2027-03-25, last used never: nightly report"
            def self.line_of(token)
              ends = token.expires_at
              used = token.last_used_at
              verb = token.expired? ? "expired" : "expires"
              last = used.nil? ? "never" : used.strftime("%Y-%m-%d")
              until_day = ends.nil? ? "" : ends.strftime("%Y-%m-%d")
              "#{token.id} #{token.token_prefix}... #{verb} #{until_day}, last used #{last}: #{token.name}"
            end

            # `agent_token:revoke ID`
            def self.revoke_token(id, extras)
              if id.nil? || !extras.empty?
                puts "usage: ./@APP@ agent_token:revoke ID (agent_token:list prints the ids)"
                return 1
              end
              found = AgentToken.find_by(id: id.to_i)
              if found.nil?
                puts "error: no token #{id}"
                return 1
              end
              found.destroy
              puts "revoked #{found.id}: #{found.name}"
              0
            end

            # `agent_token:prune DAYS`: deletes the log's lines (AgentEvent) older
            # than that.
            def self.prune_events(given_days, extras)
              days = given_days.nil? ? 0 : AgentTokenCommand.days_from(given_days)
              if days < 1 || !extras.empty?
                puts "usage: ./@APP@ agent_token:prune DAYS (a number from 1 to #{MAX_DAYS})"
                return 1
              end
              deleted = AgentEvent.where_sql("created_at < ?", [Time.current - days * 86_400]).delete_all
              puts "deleted #{deleted} agent events older than #{days} days"
              0
            end

            # The user with this address, or nil after printing that there is none.
            def self.user_with(email)
              address = User.normalize_email_address(email)
              user = User.find_by(email_address: address)
              puts "error: no user #{address}" if user.nil?
              user
            end

            # 0 for anything but a number from 1 to MAX_DAYS.
            def self.days_from(text)
              days = text.to_i
              days.to_s == text && days >= 1 && days <= MAX_DAYS ? days : 0
            end
          end

          namespace :agent_token do
            desc "Issue a token to the user with EMAIL, for 90 days or DAYS, and print it once"
            task :issue, [:email, :name, :days] do |_task, args|
              status = AgentTokenCommand.issue_token(args[:email], args[:name], args[:days], args.extras)
              exit(status) unless status.zero?
            end

            desc "List the tokens of the user with EMAIL"
            task :list, [:email] do |_task, args|
              status = AgentTokenCommand.list_tokens(args[:email], args.extras)
              exit(status) unless status.zero?
            end

            desc "Revoke the token with ID"
            task :revoke, [:id] do |_task, args|
              status = AgentTokenCommand.revoke_token(args[:id], args.extras)
              exit(status) unless status.zero?
            end

            desc "Delete the agent events older than DAYS"
            task :prune, [:days] do |_task, args|
              status = AgentTokenCommand.prune_events(args[:days], args.extras)
              exit(status) unless status.zero?
            end
          end
        RUBY
      end
    end
  end
end
