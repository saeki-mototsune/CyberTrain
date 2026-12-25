require "strscan"
require "cybertrain/cli/port/compare/entities"
require "cybertrain/cli/port/compare/json_lines"
require "cybertrain/cli/port/compare/values"

module Cybertrain
  module CLI
    module Port
      module Compare
        # HTML (a page, a fragment, Turbo Streams) as canonical lines, one for
        # each tag or text. Two pages that a browser takes for the same have
        # the same lines; what it takes for another page (a tag, an attribute,
        # a space between two words) stays visible. Text is written with `<`
        # escaped, so a placeholder such as `<csrf>` or `<space>`, and a tag,
        # is never the text of the page.
        class Markup
          SPACE = " \t\n\f".freeze
          BOOLEAN = %w[allowfullscreen async autofocus autoplay checked controls default defer disabled
                       formnovalidate inert ismap itemscope loop multiple muted nomodule novalidate open
                       playsinline readonly required reversed selected].freeze
          # White space beside these is not shown. Every other element is taken
          # to stand in a line of text, where a space is.
          BLOCK = %w[address article aside base blockquote body br caption center col colgroup dd details dialog
                     div dl dt fieldset figcaption figure footer form frameset h1 h2 h3 h4 h5 h6 head header hr
                     html legend li link main menu meta nav ol optgroup option p pre search section source
                     summary table tbody td template tfoot th thead title tr track turbo-cable-stream-source
                     turbo-frame turbo-stream turbo-stream-source ul].to_h { |name| [name, true] }.freeze
          # In a line of text themselves, with lines of their own inside.
          BOXES = %w[button select textarea audio video object].freeze
          RAW_TEXT = %w[script style].freeze
          PRESERVED = %w[pre textarea listing].freeze
          FOREIGN = %w[svg math].freeze
          STREAMS = %w[turbo-cable-stream-source turbo-stream-source].freeze
          JSON_SCRIPTS = %r{\A(?:importmap|speculationrules|application/(?:[\w.-]+\+)?json)\z}i

          Tag = Struct.new(:name, :closing, :attributes, :empty, :raw, :finished)

          attr_reader :comments

          # +nonces+ are those the response's Content-Security-Policy names: a
          # script with another one does not run.
          def initialize(source, values, nonces = [])
            @scan = StringScanner.new(source.gsub(/\r\n?/, "\n"))
            @values = values
            @nonces = nonces
            @lines = []
            @comments = []
            @text = +""
            @last = nil
            @head = false
            @preserved = 0
            @foreign = 0
            @form = nil
          end

          def lines
            step until @scan.eos?
            flush(nil)
            @lines
          end

          private

          def step
            if @scan.scan(/<!--(?:-?>|.*?--!?>)/m)
              @comments << @scan.matched
            elsif @scan.scan(/<!--.*/m)
              flush(nil)
              emit("<unfinished comment> #{Entities.in_attribute(@scan.matched)}", raw: @scan.matched)
            elsif @scan.scan(/<!doctype\s[^>]*>/i)
              flush(nil)
              emit(@scan.matched.downcase.split.join(" ").sub(/ >\z/, ">"))
            elsif @scan.scan(%r{<[!?][^>]*>?|</[^a-zA-Z>][^>]*>?})
              # Not HTML; a browser makes a comment of it. Nobody writes one on
              # purpose, so it is shown.
              flush(nil)
              emit("<not html> #{Entities.in_attribute(@scan.matched)}", raw: @scan.matched)
            elsif @scan.match?(%r{</?[a-zA-Z]})
              tag(read_tag)
            else
              @text << (@scan.scan(/[^<]+/) || @scan.getch)
            end
          end

          def read_tag
            start = @scan.pos
            closing = !@scan.scan(%r{</}).nil?
            @scan.getch unless closing
            name = @scan.scan(%r{[^\s/>]+}).downcase
            attributes = {}
            empty = false
            until (finished = @scan.scan(/>/))
              break if @scan.eos?

              if (gap = @scan.scan(%r{[\s/]+}))
                empty = gap.end_with?("/")
                next
              end
              empty = false
              attribute(attributes)
            end
            raw = @scan.string.byteslice(start...@scan.pos)
            Tag.new(name, closing, attributes, empty, raw, !finished.nil?)
          end

          def attribute(attributes)
            name = @scan.scan(%r{=?[^\s/>=]*}).downcase
            value = nil
            if @scan.scan(/\s*=\s*/)
              value = if @scan.scan(/"([^"]*)("|\z)/) || @scan.scan(/'([^']*)('|\z)/)
                        @scan[1]
                      else
                        @scan.scan(/[^\s>]*/)
                      end
            end
            # A browser keeps the first of two attributes of one name.
            attributes[name] = value.to_s unless attributes.key?(name)
          end

          def tag(tag)
            unless tag.finished
              flush(nil)
              return emit("<unfinished tag> #{Entities.in_attribute(tag.raw)}", raw: tag.raw)
            end

            return token(tag) if @form && tag.name == "input" && token?(tag)

            flush(tag)
            @head = !tag.closing if tag.name == "head"
            if STREAMS.include?(tag.name)
              stream(tag) unless tag.closing
            elsif tag.closing
              emit("</#{tag.name}>", raw: tag.raw)
            else
              open_tag(tag)
            end
            nest(tag)
            @form = tag.closing ? nil : @lines.size - 1 if tag.name == "form"
            @last = tag
            raw_text(tag) if RAW_TEXT.include?(tag.name) && !tag.closing && @foreign.zero?
            preserved_text(tag) if PRESERVED.include?(tag.name) && !tag.closing
          end

          def token?(tag)
            tag.attributes["name"] == "authenticity_token" && tag.attributes["type"].to_s.casecmp?("hidden")
          end

          # Rails writes the hidden token of a button's form after the button,
          # CyberTrain before it. It is shown nowhere, so its line goes to the
          # head of its form.
          def token(tag)
            open_tag(tag)
            @lines.insert(@form + 1, @lines.pop)
          end

          def nest(tag)
            step = tag.closing ? -1 : 1
            @preserved = [@preserved + step, 0].max if PRESERVED.include?(tag.name)
            @foreign = [@foreign + step, 0].max if FOREIGN.include?(tag.name) && !tag.empty
          end

          def open_tag(tag)
            marks = []
            hide(tag, marks)
            drop_rails_own(tag)
            written = tag.attributes.map { |name, value| spelling(name, value) }.sort
            emit("<#{[tag.name, *written].join(" ")}>", marks: marks, raw: tag.raw)
            # In SVG and MathML the slash closes the element; in HTML it is
            # nothing.
            emit("</#{tag.name}>") if tag.empty && (@foreign.positive? || FOREIGN.include?(tag.name))
          end

          # What Rails' form helpers add to every form and CyberTrain's do not:
          # the encoding a page has anyway, and the button's own label for
          # rails-ujs, which Turbo does not read. Any other value is the
          # application's.
          def drop_rails_own(tag)
            attributes = tag.attributes
            attributes.delete("accept-charset") if tag.name == "form" && attributes["accept-charset"] == "UTF-8"
            return unless tag.name == "input" && attributes["value"] && attributes["type"] == "submit"

            attributes.delete("data-disable-with") if attributes["data-disable-with"] == attributes["value"]
          end

          # Values made for this one response. An empty one is a fault.
          def hide(tag, marks)
            attributes = tag.attributes
            nonce(attributes, "nonce", marks)
            case [tag.name, attributes["name"].to_s.downcase]
            when %w[meta csrf-token] then mask(attributes, "content", "csrf token", "csrf", marks)
            when %w[meta csp-nonce] then nonce(attributes, "content", marks)
            when %w[input authenticity_token] then mask(attributes, "value", "csrf token", "csrf", marks)
            end
          end

          def nonce(attributes, name, marks)
            known = @nonces.empty? || @nonces.include?(attributes[name])
            mask(attributes, name, "nonce", known ? "nonce" : "nonce that the policy does not name", marks)
          end

          def mask(attributes, name, rule, placeholder, marks)
            return if attributes[name].to_s.strip.empty?

            marks << Mark.new(rule, attributes[name])
            attributes[name] = Placeholder.new("<#{placeholder}>")
          end

          # A value that is written as it is.
          Placeholder = Struct.new(:text)

          def spelling(name, value)
            return "#{name}=\"#{value.text}\"" if value.is_a?(Placeholder)
            return name if value.empty? && name != "class"
            return name if BOOLEAN.include?(name)

            value = value.split(/[#{SPACE}]+/).reject(&:empty?).uniq.sort.join(" ") if name == "class"
            "#{name}=\"#{Entities.in_attribute(value)}\""
          end

          # Turbo's element for a live stream: Rails names a channel and a
          # signed stream, CyberTrain a URL with one. The other attributes stay,
          # and so does a channel of the application's own.
          def stream(tag)
            rest = tag.attributes.dup
            signed = rest.delete("signed-stream-name") || rest["src"].to_s[/[?&](?:amp;)?s=([\w=-]+--\h{64})/, 1]
            return open_tag(tag) if signed.to_s.empty?

            rest.delete("src")
            rest.delete("channel") if rest["channel"] == "Turbo::StreamsChannel"
            parts = Signed.stream_parts(signed)
            written = rest.map { |name, value| spelling(name, value) }.sort
            line = [Signed.placeholder("stream", parts.join(":")), *written].join(" ")
            emit(line, marks: [Mark.new("stream source", signed, parts)], raw: tag.raw)
          end

          def raw_text(tag)
            text = @scan.scan(%r{.*?(?=</#{tag.name}[\s/>])}mi) || @scan.scan(/.*/m)
            return if text.strip.empty?

            json = JsonLines.of(text, @values) if tag.attributes["type"].to_s.strip.match?(JSON_SCRIPTS)
            return @lines.concat(json) if json

            text.strip.split("\n", -1).each { |line| emit(line) }
          end

          # The first line break after the tag is not part of the text.
          def preserved_text(tag)
            @scan.scan(/\n/)
            return unless tag.name == "textarea"

            @text << (@scan.scan(%r{.*?(?=</textarea[\s/>])}mi) || @scan.scan(/.*/m))
          end

          def emit(text, marks: [], raw: text)
            @lines << @values.line(text, marks: marks, raw: raw)
          end

          # The text before +tag+ (nil at the end).
          def flush(tag)
            text = @text
            return if text.empty?

            @text = +""
            return preserved(text) if @preserved.positive?

            before = space_shows?(@last, :after)
            after = space_shows?(tag, :before)
            words = text.split(/[#{SPACE}]+/).reject(&:empty?)
            if words.empty?
              emit("<space>", raw: "<space>") if before && after
              return
            end

            line = Entities.in_text(words.join(" "))
            line = "<space>#{line}" if before && text.match?(/\A[#{SPACE}]/)
            line = "#{line}<space>" if after && text.match?(/[#{SPACE}]\z/)
            emit(line, raw: text)
          end

          def preserved(text)
            lines = Entities.in_text(text).split("\n", -1)
            last = lines.pop
            lines.each { |line| emit("#{line}<newline>") }
            emit(last) unless last.empty?
          end

          # Whether white space on this side of a tag separates two words.
          def space_shows?(tag, side)
            return false if tag.nil? || @head || BLOCK[tag.name]
            return false if @foreign.positive? && !%w[text tspan textpath].include?(tag.name)
            return true unless BOXES.include?(tag.name)

            # Outside a box, not at its inner edges.
            tag.closing ? side == :after : side == :before
          end
        end
      end
    end
  end
end
