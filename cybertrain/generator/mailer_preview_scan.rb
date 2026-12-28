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
    # `class XPreview < Cybertrain::MailerPreview` line and the `def name`
    # lines before `private`. A method with parameters is no preview and is
    # left out (Rails lists only methods without).
    module MailerPreviewScan
      DIR = "test/mailers/previews"

      def self.none = Array.new(0) { MailerPreviewInfo.new("", "", Array.new(0) { "" }) }

      # The previews of root's test/mailers/previews, by file name.
      # @return [Array<MailerPreviewInfo>]
      def self.scan_root(root)
        out = MailerPreviewScan.none
        dir = "#{root}/#{DIR}"
        return out unless File.directory?(dir)

        Dir.children(dir).sort.each do |name|
          next unless name.end_with?("_preview.rb")

          info = MailerPreviewScan.scan_source("#{DIR}/#{name}", SourceText.ruby_text("#{dir}/#{name}"))
          out << info unless info.preview_class.empty?
        end
        out
      end

      # The files to require, relative to root, without ".rb".
      def self.files(root)
        out = Array.new(0) { "" }
        dir = "#{root}/#{DIR}"
        return out unless File.directory?(dir)

        Dir.children(dir).sort.each { |name| out << "#{DIR}/#{name.delete_suffix(".rb")}" if name.end_with?("_preview.rb") }
        out
      end

      def self.scan_source(file, source)
        klass = ""
        actions = Array.new(0) { "" }
        private_part = false
        source.each_line do |raw|
          line = raw.strip
          if klass.empty?
            next unless line.start_with?("class ") && line.include?("Preview")

            name = line[6, line.size - 6].to_s.split("<")[0].to_s.strip
            unless name.end_with?("Preview") && name.size > 7
              raise ArgumentError, "#{file}: a preview class is named <Mailer>Preview (got #{name})"
            end

            klass = name
            next
          end
          private_part = true if line == "private" || line == "protected"
          next if private_part
          next unless line.start_with?("def ")

          word = line[4, line.size - 4].to_s
          stop = 0
          stop += 1 while stop < word.size && MailerPreviewScan.name_char?(word[stop].to_s)
          method = word[0, stop].to_s
          rest = word[stop, word.size - stop].to_s.strip
          next if method.empty? || method == "initialize"
          next if rest.start_with?("(") && !rest.start_with?("()")
          next if !rest.empty? && !rest.start_with?("(") && !rest.start_with?("=") && !rest.start_with?("#")

          actions << method
        end
        mailer = klass.empty? ? "" : Inflector.underscore(klass.delete_suffix("Preview").gsub("::", ""))
        MailerPreviewInfo.new(klass, mailer, actions)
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
                   "{ #{info.preview_class}.new.#{action} }\n"
          end
        end
        return "" if out.empty?

        "\n# The mailer previews of test/mailers/previews (D156).\n#{out}"
      end
    end
  end
end
