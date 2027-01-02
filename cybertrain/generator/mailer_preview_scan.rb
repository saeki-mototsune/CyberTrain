require "cybertrain/generator/inflector"

module Cybertrain
  module Gen
    # One preview class of test/mailers/previews (D156): its class name
    # ("UserMailerPreview"), the mailer key ("user_mailer") and its public
    # methods without parameters, in order.
    class MailerPreviewInfo
      attr_reader :preview_class, :preview_mailer, :preview_actions

      def initialize(preview_class, preview_mailer, preview_actions)
        @preview_class = preview_class
        @preview_mailer = preview_mailer
        @preview_actions = preview_actions
      end
    end

    # Reads the preview classes as text, as gen reads mailers: the
    # `class XPreview < ActionMailer::Preview` line, in the modules around it, and the `def name`
    # lines before `private`. A method with parameters is no preview and is
    # left out (Rails lists only methods without).
    module MailerPreviewScan
      DIR = "test/mailers/previews"

      def self.none = Array.new(0) { MailerPreviewInfo.new("", "", Array.new(0) { "" }) }

      # The previews of root's test/mailers/previews and the directories in it,
      # by path.
      # @return [Array<MailerPreviewInfo>]
      def self.scan_root(root)
        out = MailerPreviewScan.none
        files(root).each do |path|
          file = "#{path}.rb"
          info = scan_source(file, SourceText.ruby_text("#{root}/#{file}"))
          out << info unless info.preview_class.empty?
        end
        out
      end

      # The files to require, relative to root, without ".rb".
      def self.files(root)
        out = Array.new(0) { "" }
        add_files(root, DIR, out)
        out
      end

      def self.add_files(root, dir, out)
        return nil unless File.directory?("#{root}/#{dir}")

        Dir.children("#{root}/#{dir}").sort.each do |name|
          if name.end_with?("_preview.rb")
            out << "#{dir}/#{name.delete_suffix(".rb")}"
          elsif File.directory?("#{root}/#{dir}/#{name}")
            add_files(root, "#{dir}/#{name}", out)
          end
        end
        nil
      end

      def self.scan_source(file, source)
        klass = ""
        around = Array.new(0) { "" }
        actions = Array.new(0) { "" }
        hidden = false
        source.each_line do |raw|
          line = raw.strip
          if klass.empty?
            if line.start_with?("module ")
              around << line.delete_prefix("module ").split(";").first.to_s.strip
            elsif line.start_with?("class ") && line.include?("Preview")
              klass = preview_name(file, line, around)
            end
            next
          end
          hidden = true if line == "private" || line == "protected"
          hidden = false if line == "public"
          next if hidden || !line.start_with?("def ")

          action = action_name(line.delete_prefix("def ").lstrip)
          actions << action unless action.empty?
        end
        MailerPreviewInfo.new(klass, Inflector.underscore(klass.delete_suffix("Preview").gsub("::", "")), actions)
      end

      # The class's full name, from its `class` line and the modules it is in.
      def self.preview_name(file, line, around)
        name = line.delete_prefix("class ").split("<").first.to_s.split(";").first.to_s.strip
        unless name.end_with?("Preview") && name.size > 7
          message = "#{file}: a preview class is named <Mailer>Preview (got #{name})"
          raise ArgumentError, message
        end
        (around + [name]).join("::")
      end

      # The method's name when it takes nothing; "" for any other.
      def self.action_name(text)
        stop = 0
        stop += 1 while stop < text.size && name_char?(text[stop].to_s)
        name = text[0, stop].to_s
        rest = text[stop, text.size - stop].to_s.strip
        return "" if name == "initialize" || (rest.start_with?("(") && !rest.start_with?("()"))
        return "" unless rest.empty? || ["(", "=", "#", ";"].include?(rest[0].to_s)

        name
      end

      def self.name_char?(ch)
        (ch >= "a" && ch <= "z") || (ch >= "0" && ch <= "9") || ch == "_"
      end

      # The registrations gen/mailers.rb ends with ("" for none).
      def self.registrations(infos)
        out = +""
        infos.each do |info|
          info.preview_actions.each do |action|
            out << "Cybertrain::MailerPreviews.register(\"#{info.preview_mailer}\", \"#{action}\") " \
                   "{ ::#{info.preview_class}.new.#{action} }\n"
          end
        end
        return "" if out.empty?

        "\n# The mailer previews of test/mailers/previews (D156).\n#{out}"
      end
    end
  end
end
