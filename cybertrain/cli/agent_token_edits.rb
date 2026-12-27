# The lines `cybertrain generate agent_tokens`, a generator of the package
# cybertrain-agent, adds to the files `generate authentication` writes, so
# that a token's owner acts as themselves and a new password ends the tokens
# with the other sign-ins:
#
#   app/models/user.rb                           the callback that ends the tokens
#   app/controllers/concerns/authentication.rb   resume_session's hook, resume_agent
#   app/views/accounts/edit.html.erb             the link to the tokens' page
#
# and the comments in COMMENTS, which say what a new password ends.
#
# Text in, text out. Both generators use it: agent_tokens on the
# application's files, authentication on its templates once
# app/models/agent_token.rb is there (kept), so that running it again,
# with --force too and without the package, keeps the lines: a new password
# has to go on ending the tokens.
#
# A line is looked for, and put, inside the class or the method it belongs
# to (block_range), never at the first place in the file that reads like it.
require "cybertrain/cli/source_edit"

module Cybertrain
  module CLI
    module AgentTokenEdits
      # What tells an application that has the tokens from one that has not.
      TOKEN_MODEL = "app/models/agent_token.rb"

      USER_MODEL = "app/models/user.rb"
      CONCERN = "app/controllers/concerns/authentication.rb"
      ACCOUNT_VIEW = "app/views/accounts/edit.html.erb"

      # The files without whose lines the tokens are not safe or do not work.
      REQUIRED_FILES = [USER_MODEL, CONCERN].freeze

      # The hook, on the line after those of resume_session that reset the
      # instance variables.
      HOOK = "return resume_agent if agent_request?"

      REVOKE_CALLBACK = "before_update { |user| user.revoke_agent_tokens_on_new_password }"
      ONE_TRANSACTION = "after_rollback { |user| nil }"

      ACCOUNT_VIEW_ANCHOR = "<h2><%= t(\".delete_title\") %></h2>"
      ACCOUNT_VIEW_LINK = "<p><%= link_to t(\".agent_tokens\"), account_agent_tokens_path %></p>"

      # What the authentication's comments say a new password ends, and what
      # they say with the tokens: [path, text, text with the tokens]. A
      # comment that reads otherwise stays as it is.
      COMMENTS = [
        ["app/controllers/accounts_controller.rb",
         "  # A new password ends every other session of the user and starts this\n" \
         "  # browser's again (restart_sessions). A new password or address ends\n" \
         "  # every password reset link sent before (they are bound to both).\n",
         "  # A new password ends every other session and every agent token of the user\n" \
         "  # (app/models/user.rb), and starts this browser's session again\n" \
         "  # (restart_sessions). A new password or address ends every password reset\n" \
         "  # link sent before (they are bound to both).\n"],
        ["app/controllers/passwords_controller.rb",
         "each browser signs in again, with the new\n  # password.\n",
         "each browser signs in again, with the new\n" \
         "  # password. The user's agent tokens end too (app/models/user.rb).\n"],
        ["lib/tasks/user.rake",
         "# that has it (which signs that user's browsers out: their sessions'\n" \
         "# password key no longer matches; and clears a lockout, User#locked?).\n",
         "# that has it (which signs that user's browsers out: their sessions'\n" \
         "# password key no longer matches; ends their agent tokens; and clears a\n" \
         "# lockout, User#locked?).\n"]
      ].freeze

      # Every file edited.
      EDITED_FILES = (REQUIRED_FILES + [ACCOUNT_VIEW] + COMMENTS.map { |comment| comment[0] }).freeze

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
        return edit_user_model(text) if path == USER_MODEL
        return edit_concern(text) if path == CONCERN
        return edit_account_view(text) if path == ACCOUNT_VIEW

        COMMENTS.each { |comment| return text.sub(comment[1]) { comment[2] } if comment[0] == path }
        text
      end

      # The callbacks at the top of the class, the method at its end.
      def self.edit_user_model(text)
        range = block_range(text, 0, text.size, "class User")
        return "" if range[0] < 0

        out = text
        unless code_line?(out[range[0], range[1] - range[0]].to_s, "def revoke_agent_tokens_on_new_password")
          out = inserted(out, range[1], "\n#{SourceEdit.indent(revoke_method)}")
        end
        unless code_line?(out[range[0], range[1] - range[0]].to_s, REVOKE_CALLBACK)
          out = inserted(out, range[0], "#{SourceEdit.indent(revoke_callbacks)}\n")
        end
        out
      end

      def self.revoke_callbacks
        <<~RUBY
          # A new password, whatever sets it, ends the user's agent tokens.
          #{REVOKE_CALLBACK}
          # A model with this callback saves in one transaction: the old password
          # and the tokens end together, or neither does.
          #{ONE_TRANSACTION}
        RUBY
      end

      def self.revoke_method
        <<~'RUBY'
          # Deletes the user's agent tokens when this save replaces the password the
          # row holds. The UPDATE locks the row first: a token being issued for the
          # old password (AgentTokensController#issue_token) is there to be deleted,
          # or is not issued. When `authenticate` has already saved a new hash of
          # the same password, the UPDATE finds no row and the tokens stay.
          # Public, as the validate_ methods are, for the callback.
          def revoke_agent_tokens_on_new_password
            return nil unless password_digest_changed?

            others = User.where(id: id).where_sql("password_digest != ?", [password_digest])
            replaced = others.update_all(password_digest: password_digest)
            AgentToken.where(user_id: id).delete_all if replaced == 1
            nil
          end
        RUBY
      end

      def self.edit_concern(text)
        concern = block_range(text, 0, text.size, "module Authentication")
        return "" if concern[0] < 0

        resume = block_range(text, concern[0], concern[1], "  def resume_session")
        return "" if resume[0] < 0

        out = text
        unless code_line?(text[concern[0], concern[1] - concern[0]].to_s, "def resume_agent")
          # After resume_session's `end`.
          after = resume[1] + "  end\n".size
          out = inserted(out, after, "\n#{SourceEdit.indent(resume_agent_method(!text.index("confirmed?").nil?))}")
        end
        unless code_line?(text[resume[0], resume[1] - resume[0]].to_s, HOOK)
          at = reset_lines_end(text, resume[0], resume[1])
          return "" if at < 0

          out = inserted(out, at, "    #{HOOK}\n")
        end
        out
      end

      # The concern's method. With `confirmable`, a user whose address is
      # not confirmed yet is refused too.
      def self.resume_agent_method(confirmable)
        gone = "# @current_session: there is no sign-in to end or to restart. A user who\n"
        gone += if confirmable
                  "# is gone, or whose address is not confirmed yet, is refused here rather\n" \
                    "# than taken for a visitor. A lockout (User#locked?) refuses new sign-ins\n" \
                    "# and ends none, so the user's tokens keep working as their browsers do.\n"
                else
                  "# is gone is refused here rather than taken for a visitor. A lockout\n" \
                    "# (User#locked?) refuses new sign-ins and ends none, so the user's tokens\n" \
                    "# keep working as their browsers do.\n"
                end
        test = confirmable ? "user.nil? || !user.confirmed?" : "user.nil?"
        <<~RUBY
          # A program's request with a user's token (AgentToken, cybertrain
          # generate agent_tokens): its user is the current user, so every
          # before_action judges them as it does in their browser. No
          #{gone.chomp}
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

      # Where the body of the class, module or method whose first line starts
      # with `head` (its indentation included) starts and ends in text, looked
      # for between the offsets from and to: [offset after that line, offset
      # of its `end` line], [-1, -1] when there is none. Its end is the first
      # `end` as far in as its first line.
      def self.block_range(text, from, to, head)
        margin = head[0, head.size - head.lstrip.size].to_s
        start = -1
        at = from
        while at < to
          stop = text.index("\n", at)
          stop = text.size if stop.nil?
          line = text[at, stop - at].to_s
          if start < 0
            start = stop + 1 if opens?(line, head)
          elsif line.rstrip == "#{margin}end"
            return [start, at]
          end
          at = stop + 1
        end
        [-1, -1]
      end

      # Whether line is `head` and then no more of the name: "class User" and
      # "class User < Model" for "class User", not "class UserImport".
      def self.opens?(line, head)
        return false unless line.start_with?(head)

        rest = line[head.size, line.size - head.size].to_s
        rest.strip.empty? || rest.start_with?(" ") || rest.start_with?("(")
      end

      # Where the line after the leading `@x = nil` lines of a method's body
      # (between the offsets from and to) starts, -1 unless @current_user is
      # among them.
      def self.reset_lines_end(text, from, to)
        at = from
        user_reset = false
        while at < to
          stop = text.index("\n", at)
          break if stop.nil?

          line = text[at, stop - at].to_s.strip
          break unless line.start_with?("@") && line.end_with?(" = nil")

          user_reset = true if line == "@current_user = nil"
          at = stop + 1
        end
        user_reset ? at : -1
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
