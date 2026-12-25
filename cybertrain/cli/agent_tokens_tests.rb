# The tests `cybertrain generate agent_tokens` writes, in the shape of
# authentication_tests.rb's: classes that `cybertrain test` runs in one
# program, on test/fixtures/users.yml's users.
#
#   test/models/agent_token_test.rb                 issue, grant_for, what ends a token
#   test/models/agent_event_test.rb                 the log's lines
#   test/controllers/agent_tokens_controller_test.rb   the page, and what a new password ends
#   test/integration/agent_identity_test.rb         resume_session with a program's request
#   test/tasks/agent_token_test.rb                  the commands
module Cybertrain
  module CLI
    module AgentTokens
      def self.token_model_test(confirmable = false)
        text = <<~'RUBY'
          # AgentToken (cybertrain generate agent_tokens): what is stored of a token,
          # whom it acts for, and what ends it.
          require "test_helper"

          class AgentTokenTest < ActiveSupport::TestCase
            # A token for user, as a program holds it.
            def token_for(user, days = 90)
              issued = AgentToken.issue(user, "laptop", days)
              issued[1].to_s
            end

            test "a token is stored as its digest" do
              raw = token_for(users(:one), 30)
              assert raw.start_with?("ctat_")
              assert_equal 37, raw.size
              record = AgentToken.first
              assert_equal Digest::SHA256.hexdigest(raw), record.token_digest
              assert_equal raw[0, 9], record.token_prefix
              assert_equal "laptop", record.name
              left = record.expires_at.to_i - Time.current.to_i
              assert left > 30 * 86_400 - 60 && left <= 30 * 86_400
              refute token_for(users(:one)) == raw
            end

            test "a token without a name, or with a long one, is not issued" do
              ["  ", "x" * 101].each do |name|
                issued = AgentToken.issue(users(:one), name, 90)
                assert_equal "", issued[1].to_s
              end
              assert_equal 0, AgentToken.count
            end

            test "grant_for names the token and its user" do
              raw = token_for(users(:two))
              grant = AgentToken.grant_for(raw)
              refute grant.nil?
              assert_equal users(:two).id, grant.agent_user_id
              assert_equal AgentToken.first.id, grant.agent_token_id
              assert_equal "laptop", grant.agent_token_name
            end

            test "grant_for knows no other token" do
              raw = token_for(users(:one))
              digest = AgentToken.first.token_digest
              ["", "ctat_", raw[0, 36].to_s, "#{raw}1", "ctat_#{"1" * 32}", digest].each do |other|
                assert AgentToken.grant_for(other).nil?, other
              end
              AgentToken.first.destroy
              assert AgentToken.grant_for(raw).nil?
            end

            test "a token ends when it expires" do
              raw = token_for(users(:one), 30)
              travel_to(Time.current + 30 * 86_400 - 60) { refute AgentToken.grant_for(raw).nil? }
              travel_to(Time.current + 30 * 86_400 + 1) { assert AgentToken.grant_for(raw).nil? }
            end

            test "the last use is written at most once a minute" do
              raw = token_for(users(:one))
              assert_nil AgentToken.first.last_used_at
              start = Time.at(Time.current.to_i)
              travel_to(start) { AgentToken.grant_for(raw) }
              assert_equal start.to_i, AgentToken.first.last_used_at.to_i
              travel_to(start + 59) { AgentToken.grant_for(raw) }
              assert_equal start.to_i, AgentToken.first.last_used_at.to_i
              travel_to(start + 60) { AgentToken.grant_for(raw) }
              assert_equal start.to_i + 60, AgentToken.first.last_used_at.to_i
            end

            test "a new password ends the user's tokens, however it is set" do
              token_for(users(:two))
              user = User.find(users(:one).id)
              token_for(user)
              user.password = "an0ther-s3cr3t"
              assert user.save
              assert_equal [users(:two).id], AgentToken.all.to_a.map { |t| t.user_id }
              # The same record saved again: the password it was given is not new.
              token_for(user)
              user.email_address = "ann@example.com"
              assert user.save
              assert_equal 2, AgentToken.count
              # A digest written as it is, as an import does.
              user = User.find(user.id)
              user.password_digest = Cybertrain::Password.hash("imp0rted-s3cr3t")
              assert user.save
              assert_equal 1, AgentToken.count
            end

            test "a password that is refused ends nothing" do
              user = User.find(users(:one).id)
              token_for(user)
              user.password = "short"
              refute user.save
              assert_equal 1, AgentToken.count
            end

            # User#authenticate saves a new hash of the same password once the
            # cost was raised.
            test "a new hash of the same password ends nothing" do
              user = User.find(users(:one).id)
              token_for(user)
              digest = user.password_digest
              begin
                Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
                assert user.authenticate("password")
              ensure
                Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
              end
              refute user.password_digest == digest
              user.email_address = "ann@example.com"
              assert user.save
              assert_equal 1, AgentToken.count
            end

            # A user the test makes: a fixture of the application's own may point at
            # users(:one), and the database keeps a user that rows point at.
            test "deleting the user deletes the tokens" do
              user = User.new(email_address: "ann@example.com")
              user.password = "password"
              @CONFIRMED@
              user.save!
              raw = token_for(user)
              refute AgentToken.grant_for(raw).nil?
              user.destroy
              assert_equal 0, AgentToken.count
              assert AgentToken.grant_for(raw).nil?
            end
            @UNCONFIRMED_TEST@
          end
        RUBY
        text = SourceEdit.splice(text, "@CONFIRMED@", confirmable ? "    user.confirmed_at = Time.current\n" : "")
        SourceEdit.splice(text, "@UNCONFIRMED_TEST@", confirmable ? unconfirmed_test : "")
      end

      def self.unconfirmed_test
        SourceEdit.indent(<<~'RUBY')

          test "a user whose address is not confirmed has no working token" do
            user = users(:two)
            raw = token_for(user)
            user.update_columns(confirmed_at: nil)
            assert AgentToken.grant_for(raw).nil?
            user.update_columns(confirmed_at: Time.current)
            refute AgentToken.grant_for(raw).nil?
          end
        RUBY
      end

      def self.event_model_test
        <<~'RUBY'
          # AgentEvent (cybertrain generate agent_tokens): the line of a call, written
          # before it runs and completed after it.
          require "test_helper"

          class AgentEventTest < ActiveSupport::TestCase
            # A call of articles_update with a token of users(:two).
            def entry
              made = Cybertrain::Agent::Entry.new(Cybertrain::Agent::Grant.new(7, users(:two).id, "laptop"))
              made.agent_tool = "articles_update"
              made.agent_route = "PATCH /articles/:id"
              made.agent_record_id = "12"
              made.agent_arguments = "title body"
              made.agent_request_id = "req-1"
              made.agent_client_ip = "203.0.113.7"
              made
            end

            test "a call is written before it runs and completed after it" do
              call = entry
              id = AgentEvent.start(call)
              line = AgentEvent.find(id)
              assert_equal 7, line.agent_token_id
              assert_equal "laptop", line.token_name
              assert_equal users(:two).id, line.user_id
              assert_equal "articles_update", line.tool_name
              assert_equal "PATCH /articles/:id", line.tool_route
              assert_equal "12", line.record_key
              assert_equal "title body", line.argument_names
              assert_equal "", line.result
              assert_equal 0, line.status
              assert_equal "req-1", line.request_id
              assert_equal "203.0.113.7", line.ip_address
              assert_nil line.finished_at
              call.agent_result = "done"
              call.agent_status = 200
              AgentEvent.finish(id, call)
              line = AgentEvent.find(id)
              assert_equal "done", line.result
              assert_equal 200, line.status
              refute line.finished_at.nil?
            end

            test "a long text is cut to what its column holds" do
              call = entry
              call.agent_record_id = "9" * 1000
              id = AgentEvent.start(call)
              assert_equal 255, AgentEvent.find(id).record_key.size
            end

            test "a line stays when its token and its user are gone" do
              user = User.new(email_address: "ann@example.com")
              user.password = "password"
              user.save!
              AgentToken.issue(user, "laptop", 90)
              grant = Cybertrain::Agent::Grant.new(AgentToken.first.id, user.id, "laptop")
              id = AgentEvent.start(Cybertrain::Agent::Entry.new(grant))
              user.destroy
              assert_equal 0, AgentToken.count
              assert_equal user.id, AgentEvent.find(id).user_id
            end
          end
        RUBY
      end

      def self.controller_test
        <<~'RUBY'
          # The page of a user's agent tokens (cybertrain generate agent_tokens): the
          # token shown once, only for the current password, whose tokens may be
          # revoked, and what a new password does to them.
          require "test_helper"

          class AgentTokensControllerTest < ActionDispatch::IntegrationTest
            def ask_for_token(name, days, password)
              fields = { name: name, days: days, current_password: password }
              post "/account/agent_tokens", params: { agent_token: fields }
            end

            # The token a page shows, "" when it shows none.
            def shown_token(body)
              at = body.index("<code>ctat_")
              return "" if at.nil?

              text = body[at + 6, 37].to_s
              text.include?(".") ? "" : text
            end

            test "a visitor is sent to sign in" do
              get "/account/agent_tokens"
              assert_redirected_to "/session/new"
              ask_for_token("laptop", "90", "password")
              assert_redirected_to "/session/new"
              assert_equal 0, AgentToken.count
            end

            test "a new token is shown once, in the answer to the form" do
              sign_in_as users(:one)
              get "/account/edit"
              assert_includes response.body, "<a href=\"/account/agent_tokens\">"
              get "/account/agent_tokens"
              assert_response :success
              assert_equal "", shown_token(response.body)
              ask_for_token("laptop", "30", "password")
              assert_response :created
              assert_equal "no-store", response.header("Cache-Control")
              raw = shown_token(response.body)
              grant = AgentToken.grant_for(raw)
              refute grant.nil?
              assert_equal users(:one).id, grant.agent_user_id
              days = (AgentToken.first.expires_at.to_i - Time.current.to_i + 60) / 86_400
              assert_equal 30, days
              get "/account/agent_tokens"
              assert_includes response.body, "laptop"
              refute response.body.include?(raw)
            end

            test "a wrong password, or no name, issues nothing" do
              sign_in_as users(:one)
              ask_for_token("laptop", "90", "wrong-password")
              assert_response :unprocessable_entity
              assert_includes response.body, "<p class=\"alert\">That is not your current password.</p>"
              assert_includes response.body, "value=\"laptop\""
              ask_for_token(" ", "90", "password")
              assert_response :unprocessable_entity
              assert_includes response.body, "Name can&#39;t be blank"
              assert_equal 0, AgentToken.count
            end

            test "days the form does not offer are the default" do
              sign_in_as users(:one)
              ask_for_token("laptop", "36500", "password")
              days = (AgentToken.first.expires_at.to_i - Time.current.to_i + 60) / 86_400
              assert_equal 90, days
            end

            # The clock held still, so that the attempts share one window.
            test "the eleventh attempt is refused for a while" do
              travel_to(Time.at(2_000_000_000)) do
                sign_in_as users(:one)
                10.times { ask_for_token("laptop", "90", "wrong-password") }
                ask_for_token("laptop", "90", "password")
                assert_redirected_to "/account/agent_tokens"
                assert_equal 0, AgentToken.count
                travel 3.minutes
                ask_for_token("laptop", "90", "password")
                assert_equal 1, AgentToken.count
              end
            end

            # A browser left open guesses the password no more often on two pages
            # than on one.
            test "guesses here and on the account page count together" do
              travel_to(Time.at(2_000_000_000)) do
                sign_in_as users(:one)
                5.times { patch "/account", params: { user: { current_password: "wrong-password" } } }
                5.times { ask_for_token("laptop", "90", "wrong-password") }
                assert_response :unprocessable_entity
                ask_for_token("laptop", "90", "password")
                assert_redirected_to "/account/agent_tokens"
                assert_equal 0, AgentToken.count
                patch "/account", params: { user: { current_password: "wrong-password" } }
                assert_redirected_to "/account/edit"
              end
            end

            test "a user sees and revokes only their own tokens" do
              AgentToken.issue(users(:one), "ones token", 90)
              AgentToken.issue(users(:two), "twos token", 90)
              ones = AgentToken.find_by(name: "ones token")
              twos = AgentToken.find_by(name: "twos token")
              sign_in_as users(:one)
              get "/account/agent_tokens"
              assert_includes response.body, "ones token"
              refute response.body.include?("twos token")
              delete "/account/agent_tokens/#{twos.id}"
              assert_response :not_found
              delete "/account/agent_tokens/#{ones.id}"
              assert_redirected_to "/account/agent_tokens"
              assert_equal 1, AgentToken.count
              assert_equal twos.id, AgentToken.first.id
            end

            test "a new password on the account page revokes the user's tokens" do
              AgentToken.issue(users(:one), "ones token", 90)
              AgentToken.issue(users(:two), "twos token", 90)
              sign_in_as users(:one)
              fields = { current_password: "password", password: "n3w-s3cr3t", password_confirmation: "n3w-s3cr3t" }
              patch "/account", params: { user: fields }
              assert_equal 1, AgentToken.count
              assert_equal "twos token", AgentToken.first.name
            end

            # Also when the page's check saved a new hash of the password (the cost
            # raised: User#authenticate).
            test "a new address alone keeps the user's tokens" do
              AgentToken.issue(users(:one), "ones token", 90)
              sign_in_as users(:one)
              patch "/account", params: { user: { current_password: "password", email_address: "ann@example.com" } }
              assert_redirected_to "/account/edit"
              begin
                Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS + 1
                patch "/account", params: { user: { current_password: "password", email_address: "bea@example.com" } }
              ensure
                Cybertrain::Password.iterations = Cybertrain::Password::TEST_ITERATIONS
              end
              assert_redirected_to "/account/edit"
              assert_equal 1, AgentToken.count
            end

            test "a password reset revokes the user's tokens" do
              AgentToken.issue(users(:one), "ones token", 90)
              AgentToken.issue(users(:two), "twos token", 90)
              reset = users(:one).password_reset_token
              put "/passwords/#{reset}", params: { password: "n3w-s3cr3t", password_confirmation: "n3w-s3cr3t" }
              assert_redirected_to "/session/new"
              assert_equal 1, AgentToken.count
              assert_equal "twos token", AgentToken.first.name
            end
          end
        RUBY
      end

      # resume_session is private (the concern's): a controller made for the
      # test runs it on a Context that carries a program's call, as the
      # framework makes one for a verified token.
      def self.identity_test(confirmable = false)
        text = <<~'RUBY'
          # Whom a program's request acts for (cybertrain generate agent_tokens): the
          # Authentication concern's resume_session makes the token's user the current
          # user, and the same before_actions judge them.
          require "test_helper"

          class AgentIdentityProbeController < ApplicationController
            # The current user's address after resume_session, "" for none.
            def probe_resumed_address
              resume_session
              user = @current_user
              user.nil? ? "" : user.email_address.to_s
            end

            def probe_agent_admin
              require_admin
            end
          end

          class AgentIdentityTest < ActionDispatch::IntegrationTest
            # A controller handling a program's request for the user with this id.
            def probe_for(user_id)
              ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/", {}, ""))
              ctx.session = Cybertrain::Session.new
              ctx.agent_call = Cybertrain::AgentCall.new(user_id, "")
              AgentIdentityProbeController.new(ctx)
            end

            test "the token's user is the current user" do
              probe = probe_for(users(:two).id)
              assert_equal "two@example.com", probe.probe_resumed_address
              refute probe.performed?
              assert_equal 0, Session.count
            end

            test "require_admin judges the token's user" do
              admin = probe_for(users(:one).id)
              admin.probe_resumed_address
              admin.probe_agent_admin
              refute admin.performed?
              other = probe_for(users(:two).id)
              other.probe_resumed_address
              other.probe_agent_admin
              assert_equal 404, other.response.status
            end

            test "a user who is gone is refused, not taken for a visitor" do
              probe = probe_for(0)
              assert_equal "", probe.probe_resumed_address
              assert_equal 403, probe.response.status
            end

            test "a lockout stops new sign-ins, not the user's tokens" do
              user = users(:two)
              user.update_columns(locked_until: Time.current + 3600)
              assert_equal "two@example.com", probe_for(user.id).probe_resumed_address
            end
            @UNCONFIRMED_TEST@
          end
        RUBY
        SourceEdit.splice(text, "@UNCONFIRMED_TEST@", confirmable ? unconfirmed_identity_test : "")
      end

      def self.unconfirmed_identity_test
        SourceEdit.indent(<<~'RUBY')

          test "a user whose address is not confirmed is refused" do
            user = users(:two)
            user.update_columns(confirmed_at: nil)
            probe = probe_for(user.id)
            assert_equal "", probe.probe_resumed_address
            assert_equal 403, probe.response.status
          end
        RUBY
      end

      def self.tasks_test
        <<~'RUBY'
          # The agent_token commands (cybertrain generate agent_tokens,
          # lib/tasks/agent_token.rake).
          require "test_helper"

          class AgentTokenTaskTest < ActiveSupport::TestCase
            test "agent_token:issue issues for 90 days, or for DAYS" do
              assert_equal 0, Cybertrain::Tasks.invoke("agent_token:issue", ["One@Example.com", "nightly report"])
              assert_equal 0, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", "short", "7"])
              assert_equal ["nightly report", "short"], AgentToken.all.order(id: :asc).to_a.map { |t| t.name.to_s }
              now = Time.current.to_i - 60
              days = AgentToken.all.order(id: :asc).to_a.map { |t| (t.expires_at.to_i - now) / 86_400 }
              assert_equal [90, 7], days
              assert_equal users(:one).id, AgentToken.first.user_id
            end

            test "agent_token:issue refuses an unknown user, a blank name and days that are no number" do
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["nobody@example.com", "x"])
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", " "])
              ["0", "-1", "ten", "3651"].each do |days|
                assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com", "x", days])
              end
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:issue", ["one@example.com"])
              assert_equal 0, AgentToken.count
            end

            test "agent_token:list and agent_token:revoke" do
              AgentToken.issue(users(:one), "laptop", 90)
              token = AgentToken.first
              assert AgentTokenCommand.line_of(token).end_with?(", last used never: laptop")
              assert_equal 0, Cybertrain::Tasks.invoke("agent_token:list", ["one@example.com"])
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:list", ["nobody@example.com"])
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:revoke", ["0"])
              assert_equal 0, Cybertrain::Tasks.invoke("agent_token:revoke", [token.id.to_s])
              assert_equal 0, AgentToken.count
            end

            test "./app user, which sets a password, revokes the user's tokens" do
              AgentToken.issue(users(:one), "ones token", 90)
              AgentToken.issue(users(:two), "twos token", 90)
              assert_equal 0, Cybertrain::Tasks.invoke("user", ["one@example.com", "n3w-s3cr3t"])
              assert_equal 1, AgentToken.count
              assert_equal "twos token", AgentToken.first.name
            end

            test "agent_token:prune deletes old events" do
              entry = Cybertrain::Agent::Entry.new(Cybertrain::Agent::Grant.new(1, 1, "laptop"))
              travel_to(Time.current - 40 * 86_400) { AgentEvent.start(entry) }
              kept = AgentEvent.start(entry)
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:prune")
              assert_equal 1, Cybertrain::Tasks.invoke("agent_token:prune", ["0"])
              assert_equal 0, Cybertrain::Tasks.invoke("agent_token:prune", ["30"])
              assert_equal 1, AgentEvent.count
              assert_equal kept, AgentEvent.first.id
            end
          end
        RUBY
      end
    end
  end
end
