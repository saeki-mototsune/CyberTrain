module Cybertrain
  module CLI
    module Port
      module Compare
        # The date-times in a line of text. The two applications run at two
        # moments, so a row that a request writes carries two times: they are
        # the same when they are at most TOLERANCE apart. The notation has to
        # be the same (separator, digits of the fraction, offset): a client
        # reads that too, and a time shown in another zone is a difference
        # even when it is the same instant.
        module Times
          TOLERANCE = 2 # seconds
          MONTHS = %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec].freeze

          ISO = /(?<![\w.-])(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d):(\d\d(?:\.\d{1,9})?)( ?(?:Z|UTC|[+-]\d\d:?\d\d))?(?!\w)/
          # HTTP's date and RSS's.
          NAMED = /\b[A-Z][a-z]{2}, (\d\d?) ([A-Z][a-z]{2}) (\d{4}) (\d\d):(\d\d):(\d\d) (GMT|UTC|[+-]\d{4})(?!\w)/
          # Epoch seconds or milliseconds. Not after a slash: that is an id.
          EPOCH = %r{(?<![\w./-])[1-4]\d{9}(?:\d{3})?(?:\.\d{1,9})?(?![\w-])}
          ANY = Regexp.union(ISO, NAMED, EPOCH)
          MAYBE = /\d:\d\d:\d\d|\d{10}/
          # 2008 to 2099. Below it are the ids Rails gives to fixtures, which
          # are numbers up to 2**30.
          EPOCHS = (1_200_000_000..4_102_444_800).freeze
          # Around the moment of the recording: any other number of ten digits
          # is an amount or a telephone number.
          YEAR = 366 * 86_400

          # +text+ with each date-time as its notation, and the instants. +at+
          # is when the recording was made.
          def self.split(text, at = nil)
            return [text, []] unless text.match?(MAYBE)

            instants = []
            skeleton = text.gsub(ANY) do |found|
              instant, notation = parsed(found, at ? (at - YEAR..at + YEAR) : EPOCHS)
              next found if instant.nil?

              instants << instant
              "<time #{notation}>"
            end
            [skeleton, instants]
          end

          def self.near?(ours, theirs)
            ours.size == theirs.size && ours.zip(theirs).all? { |a, b| (a - b).abs <= TOLERANCE }
          end

          def self.parsed(found, epochs)
            if (m = ISO.match(found))
              zone = m[7].to_s
              digits = found[0, found.size - zone.size]
              [instant(m[1], m[2], m[3], m[4], m[5], m[6], zone), digits.gsub(/\d/, "0") + zone]
            elsif (m = NAMED.match(found))
              month = MONTHS.index(m[2])
              [month && instant(m[3], month + 1, m[1], m[4], m[5], m[6], m[7]), "named #{m[7]}"]
            else
              epoch(found, epochs)
            end
          rescue ArgumentError
            nil # the 45th of a month: digits that are no time
          end

          def self.instant(year, month, day, hour, minute, second, zone)
            at = Time.utc(year.to_i, month.to_i, day.to_i, hour.to_i, minute.to_i, 0).to_i + second.to_r
            return at unless (m = zone.match(/([+-])(\d\d):?(\d\d)/))

            offset = (m[2].to_i * 3600) + (m[3].to_i * 60)
            m[1] == "+" ? at - offset : at + offset
          end

          def self.epoch(found, epochs)
            whole = found[/\A\d+/]
            at = whole.size == 13 ? found.to_r / 1000 : found.to_r
            [at, found.gsub(/\d/, "0")] if epochs.cover?(at)
          end
          private_class_method :parsed, :instant, :epoch
        end
      end
    end
  end
end
