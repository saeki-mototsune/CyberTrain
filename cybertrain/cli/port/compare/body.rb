require "digest"
require "cybertrain/cli/port/compare/json_lines"
require "cybertrain/cli/port/compare/markup"

module Cybertrain
  module CLI
    module Port
      module Compare
        # What a response's body is, and its canonical lines.
        module Body
          HTML = %r{\A(?:text/html|application/xhtml\+xml|text/vnd\.turbo-stream\.html)\z}
          JSON_TYPE = %r{\A(?:application|text)/(?:[\w.-]+\+)?json\z}
          TEXT = %r{\A(?:text/.*|application/(?:javascript|ecmascript|xml|x-ndjson|yaml|x-yaml)|.*\+xml)\z}
          # The page Rails before 7.1 sends with a redirect.
          REDIRECT_PAGE = %r{\A<html><body>You are being <a href="[^"]*">redirected</a>\.</body></html>\z}

          def self.media_type(content_type)
            content_type.to_s.split(";").first.to_s.strip.downcase
          end

          def self.kind(content_type)
            case media_type(content_type)
            when HTML then :html
            when JSON_TYPE then :json
            when TEXT then :text
            else :bytes
            end
          end

          # The body as UTF-8, or nil when it is not.
          def self.utf8(body)
            text = body.dup.force_encoding(Encoding::UTF_8)
            text if text.valid_encoding?
          end

          def self.digest(response)
            return response.sha256.to_s.downcase if response.body.nil?

            Digest::SHA256.hexdigest(response.body)
          end

          def self.described(response)
            size = "#{response.body.bytesize} bytes, " if response.body
            "#{size}sha256 #{digest(response)}"
          end

          # [lines, comments] of both texts, read as +kind+. When one of them
          # cannot be read so, both are taken as text.
          def self.lines(kind, texts, values, nonces)
            case kind
            when :html
              texts.each_index.map do |i|
                markup = Markup.new(texts[i], values[i], nonces[i])
                [markup.lines, markup.comments]
              end
            when :json
              read = texts.each_index.map { |i| JsonLines.of(texts[i], values[i]) }
              read.all? ? read.map { |lines| [lines, []] } : plain(texts, values)
            else plain(texts, values)
            end
          rescue StandardError
            plain(texts, values)
          end

          def self.plain(texts, values)
            texts.each_index.map do |i|
              lines = texts[i].split("\n", -1)
              last = lines.pop
              lines << "#{last}<no line break at the end>" unless last.to_s.empty?
              [lines.map { |line| values[i].line(line) }, []]
            end
          end
          private_class_method :plain
        end
      end
    end
  end
end
