require "yaml"
require "cybertrain/cli/port"

module Cybertrain
  module CLI
    module Port
      module Compare
        # The differences the application's owner has decided to keep, each
        # with its reason. An entry that no longer matches anything is stale:
        # it would hide the next difference in its place.
        class Accepted
          KEYS = %w[request difference rails cybertrain reason].freeze
          KIND = /\A(?:status|body|header [^\s:]+|cookie \S.*)\z/

          Entry = Struct.new(:request, :difference, :rails, :cybertrain, :reason, keyword_init: true) do
            def matches?(method, path, found)
              difference == found.kind && covers?("#{method} #{path}") &&
                (rails.nil? || rails == found.rails) && (cybertrain.nil? || cybertrain == found.cybertrain)
            end

            def covers?(line) = line.match?(/\A#{request.split("*", -1).map { |part| Regexp.escape(part) }.join(".*")}\z/m)

            def to_s = "#{difference} of #{request} (#{reason})"
          end

          def self.load(path)
            name = Port.plain(path)
            list = YAML.safe_load(File.read(path, encoding: "UTF-8"))
            raise InvalidArgument, "#{name} is not a list of accepted differences" unless list.nil? || list.is_a?(Array)

            new(list.to_a.each_with_index.map { |fields, i| entry(fields, "#{name}, entry #{i + 1}") })
          rescue SystemCallError => e
            raise InvalidArgument, "#{name} cannot be read: #{Port.plain(e.message)}"
          rescue Psych::Exception, EncodingError, ArgumentError => e
            raise InvalidArgument, "#{name} is not YAML this command reads: #{Port.plain(e.message)}"
          end

          def self.entry(fields, where)
            raise InvalidArgument, "#{where}: not a list of `name: value`" unless fields.is_a?(Hash)

            unknown = fields.keys.map(&:to_s) - KEYS
            unless unknown.empty?
              raise InvalidArgument, "#{where}: unknown key #{Port.plain(unknown.first)} (known: #{KEYS.join(", ")})"
            end

            texts = fields.to_h { |key, value| [key.to_sym, written(key, value, where)] }
            %i[request difference reason].each do |key|
              raise InvalidArgument, "#{where}: #{key} is missing" if texts[key].to_s.strip.empty?
            end
            unless texts[:difference].match?(KIND)
              raise InvalidArgument, "#{where}: difference is status, body, header NAME or cookie NAME, " \
                                     "not #{Port.plain(texts[:difference])}"
            end

            texts[:difference] = texts[:difference].downcase if texts[:difference].start_with?("header ")
            Entry.new(**texts)
          end

          # A block of YAML text ends with a line break that no difference has.
          def self.written(key, value, where)
            return value.to_s.chomp if value.is_a?(String) || value.is_a?(Integer)

            raise InvalidArgument, "#{where}: #{key} has to be text; write \"\" for nothing, and quote what YAML " \
                                   "takes for a number, a date or true"
          end
          private_class_method :entry, :written

          # reason => how many differences it covered.
          attr_reader :reasons

          def initialize(entries)
            @entries = entries
            @used = {}.compare_by_identity
            @reasons = Hash.new(0)
          end

          # Every entry that matches is in use, the first one gives the reason.
          def accept?(method, path, difference)
            found = @entries.select { |entry| entry.matches?(method, path, difference) }
            return false if found.empty?

            found.each { |entry| @used[entry] = true }
            @reasons[found.first.reason] += 1
            true
          end

          def stale = @entries.reject { |entry| @used[entry] }
        end
      end
    end
  end
end
