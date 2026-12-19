# `cybertrain generate action_mailbox` and `cybertrain generate mailbox NAME`
# (docs/design.md D170). The first writes the migration of Rails' Action
# Mailbox table (action_mailbox_inbound_emails; the raw messages are Active
# Storage blobs, so `generate active_storage` comes first) and
# app/mailboxes/application_mailbox.rb; the second a mailbox class.
module Cybertrain
  module CLI
    module ActionMailbox
      SUFFIX = "_create_action_mailbox_tables.rb".freeze

      MIGRATION = <<~RUBY
        class CreateActionMailboxTables < Cybertrain::Migration::Base
          def change
            create_table :action_mailbox_inbound_emails do |t|
              t.integer :status, null: false, default: "0"
              t.string :message_id, null: false
              t.string :message_checksum, null: false
              t.timestamps
            end
            add_index :action_mailbox_inbound_emails, [:message_id, :message_checksum],
                      unique: true, name: "index_action_mailbox_inbound_emails_uniqueness"
          end
        end
      RUBY

      APPLICATION_MAILBOX = <<~RUBY
        class ApplicationMailbox < Cybertrain::Mailbox::Base
          # routing /^support@/i => :support
          # routing "help@example.com" => :support
          # routing all: :inbox
        end
      RUBY

      # Writes the migration (unless one is there) and ApplicationMailbox
      # (unless it is there). Answers the paths it created.
      # @param root [String]
      # @return [Array<String>]
      def self.generate(root)
        created = Array.new(0) { "" }
        path = Scaffold.migration_file(root, SUFFIX)
        ActionMailbox.write_once(root, path, MIGRATION, created)
        Dir.mkdir(File.join(root, "app/mailboxes")) unless File.directory?(File.join(root, "app/mailboxes"))
        ActionMailbox.write_once(root, "app/mailboxes/application_mailbox.rb", APPLICATION_MAILBOX, created)
        created
      end

      # Writes app/mailboxes/<name>_mailbox.rb.
      # @param root [String]
      # @param name [String] "support" or "bug_report"
      # @return [Array<String>]
      def self.generate_mailbox(root, name)
        under = name.downcase.delete_suffix("_mailbox")
        ok = !under.empty? && under.getbyte(0) >= 97 && under.getbyte(0) <= 122
        under.each_byte { |b| ok = false unless (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95 }
        raise ArgumentError, "a mailbox name is lower-case letters, digits and _ (support, bug_report)" unless ok

        klass = under.split("_").map { |w| w.capitalize }.join
        created = Array.new(0) { "" }
        Dir.mkdir(File.join(root, "app/mailboxes")) unless File.directory?(File.join(root, "app/mailboxes"))
        source = "class #{klass}Mailbox < ApplicationMailbox\n  def process\n    # mail.from, mail.subject, " \
                 "mail.decoded, mail.attachments\n  end\nend\n"
        ActionMailbox.write_once(root, "app/mailboxes/#{under}_mailbox.rb", source, created)
        created
      end

      def self.write_once(root, path, source, created)
        full = File.join(root, path)
        if File.exist?(full)
          puts "identical #{path}"
        else
          File.write(full, source)
          puts "create #{path}"
          created << path
        end
        nil
      end
    end
  end
end
