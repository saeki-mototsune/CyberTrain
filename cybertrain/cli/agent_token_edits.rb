# The lines `cybertrain generate agent_tokens` adds to the files `generate
# authentication` writes, so that a token's owner acts as themselves and a
# new password revokes the tokens with the other sign-ins:
#
#   app/controllers/concerns/authentication.rb   resume_session's hook, resume_agent
#   app/controllers/accounts_controller.rb       restart_sessions
#   app/controllers/passwords_controller.rb      update
#   lib/tasks/user.rake                          UserCommand.set_password
#   app/views/accounts/edit.html.erb             the link to the tokens' page
#
# Text in, text out. Both generators use it: agent_tokens on the
# application's files, authentication on its templates once
# app/models/agent_token.rb is there (kept), so that running it again,
# with --force too, keeps the lines.
require "cybertrain/cli/source_edit"

module Cybertrain
  module CLI
    module AgentTokenEdits
      # What tells an application that has the tokens from one that has not.
      TOKEN_MODEL = "app/models/agent_token.rb"

      CONCERN = "app/controllers/concerns/authentication.rb"
      ACCOUNTS_CONTROLLER = "app/controllers/accounts_controller.rb"
      PASSWORDS_CONTROLLER = "app/controllers/passwords_controller.rb"
      USER_TASKS = "lib/tasks/user.rake"
      ACCOUNT_VIEW = "app/views/accounts/edit.html.erb"

      # Every file edited.
      EDITED_FILES = [CONCERN, ACCOUNTS_CONTROLLER, PASSWORDS_CONTROLLER, USER_TASKS, ACCOUNT_VIEW].freeze

      # The hook, on the line after those of resume_session that reset the
      # instance variables.
      HOOK = "return resume_agent if agent_request?"

      # The line each file that revokes the tokens has already, and whose
      # tokens go after it.
      REVOKES = [
        [ACCOUNTS_CONTROLLER, "Session.where(user_id: @user.id).delete_all", "@user"],
        [PASSWORDS_CONTROLLER, "Session.where(user_id: user.id).delete_all", "user"],
        [USER_TASKS, "user.clear_failed_attempts!", "user"]
      ].freeze

      ACCOUNT_VIEW_ANCHOR = "<h2><%= t(\".delete_title\") %></h2>"
      ACCOUNT_VIEW_LINK = "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>"

      # `text`, which `generate authentication` is about to write to `path`,
      # with the lines when the application at `root` has the tokens.
      def self.kept(root, path, text)
        return text unless EDITED_FILES.include?(path) && File.exist?(File.join(root, TOKEN_MODEL))

        edited = edit(path, text)
        edited.empty? ? text : edited
      end

      # `text` of the file `path` with its lines: the same text when it has
      # them, "" when the place for them is gone.
      def self.edit(path, text)
        return edit_concern(text) if path == CONCERN
        return edit_account_view(text) if path == ACCOUNT_VIEW

        REVOKES.each { |spec| return edit_revoke(text, spec[1], spec[2]) if spec[0] == path }
        text
      end

      def self.edit_concern(text)
        out = text
        unless code_line?(out, HOOK)
          at = resume_session_reset_end(out)
          return "" if at < 0

          out = inserted(out, at, "    #{HOOK}\n")
        end
        unless code_line?(out, "def resume_agent")
          at = method_end(out, "  def resume_session\n")
          return "" if at < 0

          out = inserted(out, at, "\n#{SourceEdit.indent(resume_agent_method(!text.index("confirmed?").nil?))}")
        end
        out
      end

      # The concern's method. With `confirmable`, a user whose address is
      # not confirmed yet is refused too.
      def self.resume_agent_method(confirmable)
        who = confirmable ? "is gone, or whose address is not confirmed yet," : "is gone"
        test = confirmable ? "user.nil? || !user.confirmed?" : "user.nil?"
        <<~RUBY
          # A program's request with a user's token (AgentToken, cybertrain
          # generate agent_tokens): its user is the current user, so every
          # before_action judges them as it does in their browser. No
          # @current_session: there is no sign-in to end or to restart. A user who
          # #{who} is refused here rather than taken for a visitor. A
          # lockout (User#locked?) refuses new sign-ins and ends none, so the
          # user's tokens keep working like their browsers do.
          def resume_agent
            user = User.find_by(id: agent_user_id)
            if #{test}
              head :forbidden
            else
              @current_user = user
            end
            nil
          end
        RUBY
      end

      def self.edit_revoke(text, anchor, owner)
        line = "AgentToken.where(user_id: #{owner}.id).delete_all"
        return text if code_line?(text, line)

        at = text.index(anchor)
        return "" if at.nil?

        start = SourceEdit.line_start_before(text, at)
        pad = text[start, at - start].to_s
        return "" unless pad.strip.empty?

        SourceEdit.insert_after_line(text, anchor, "#{pad}#{line}\n")
      end

      def self.edit_account_view(text)
        return text unless text.index("account_agent_tokens_path").nil?
        return "" if SourceEdit.line_start(text, ACCOUNT_VIEW_ANCHOR) < 0

        SourceEdit.insert_before_line(text, ACCOUNT_VIEW_ANCHOR, "#{ACCOUNT_VIEW_LINK}\n\n")
      end

      # Whether a line of text is `code`, a comment after it allowed.
      def self.code_line?(text, code)
        found = false
        text.each_line do |line|
          stripped = line.strip
          found = true if stripped == code || stripped.start_with?("#{code} #")
        end
        found
      end

      # Where the line after resume_session's leading `@x = nil` lines
      # starts, -1 unless @current_user is among them.
      def self.resume_session_reset_end(text)
        head = "  def resume_session\n"
        start = SourceEdit.line_start(text, head)
        return -1 if start < 0

        at = start + head.size
        user_reset = false
        loop do
          stop = text.index("\n", at)
          break if stop.nil?

          line = text[at, stop - at].to_s.strip
          break unless line.start_with?("@") && line.end_with?(" = nil")

          user_reset = true if line == "@current_user = nil"
          at = stop + 1
        end
        user_reset ? at : -1
      end

      # Where the line after the `end` of the method whose first line is
      # `head` starts, -1 when there is none.
      def self.method_end(text, head)
        start = SourceEdit.line_start(text, head)
        return -1 if start < 0

        stop = text.index("\n  end\n", start)
        stop.nil? ? -1 : stop + "\n  end\n".size
      end

      # `text` with `chunk` at the offset `at`.
      def self.inserted(text, at, chunk)
        out = +""
        out << text[0, at].to_s << chunk << text[at, text.size - at].to_s
        out
      end
    end
  end
end
