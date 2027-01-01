require "cybertrain/generator/callback_scan"
require "cybertrain/generator/job_scan"
require "cybertrain/rails_error_names"

module Cybertrain
  module Gen
    # The Strings of `rescue_from "Billing::Declined"`, which no compiler
    # checks: one that names no class rescues nothing, and nothing says so.
    # gen warns of a name it does not find. It does not refuse it: the class
    # may be a package's, or Active Record's in a file that was written for
    # Rails.
    module RescueNames
      STRING = /\A(?:"([\w:]+)"|'([\w:]+)')\z/
      # Ruby's own, beside JobScan::CORE_ERRORS, and its libraries' modules.
      RUBY = %w[Exception FiberError Interrupt LoadError LocalJumpError NoMatchingPatternError NoMatchingPatternKeyError
                NoMemoryError NotImplementedError ScriptError SecurityError SignalException SocketError SyntaxError
                SystemCallError SystemExit SystemStackError UncaughtThrowError].freeze
      LIBRARIES = %w[Date Encoding Errno IO JSON Math Net OpenSSL Resolv SpinelHttp Timeout URI Zlib].freeze
      # The keys of Controller::RESCUE_NAMES, which gen does not load
      # (test/gen_callbacks.rb compares them).
      ACTION_CONTROLLER = %w[ActionController::BadRequest ActionController::InvalidAuthenticityToken
                             ActionController::MissingFile ActionController::ParameterMissing ActionController::RoutingError
                             ActionController::TooManyRequests ActionController::UnfilteredParameters
                             ActionController::UnknownFormat
                             ActionController::Redirecting::UnsafeRedirectError AbstractController::DoubleRenderError
                             ActiveModel::ForbiddenAttributesError].freeze
      # `Declined = Class.new(StandardError)`.
      ASSIGNED = /\A\s*([A-Z]\w*)\s*=\s*Class\.new\b/

      # A line per name of the controllers and their concerns that is none
      # of `defined`, of Ruby's or of the framework's.
      def self.warnings(infos, concerns, defined)
        out = Array.new(0) { "" }
        decls = CallbackScan.no_decls
        infos.each { |info| info.callback_decls.each { |d| decls << d } }
        concerns.each { |c| c.concern_callback_decls.each { |d| decls << d } }
        decls.each do |d|
          next unless d.decl_kind == "rescue"

          strings_of(d.decl_text).each do |name|
            next if known?(name.delete_prefix("::"), defined)

            line = "warning: #{d.decl_place}: rescue_from #{name.inspect}: gen finds no class of this name in app/, lib/ " \
                   "or config/, so the line may rescue nothing"
            own = "Cybertrain::#{name.split("::").last}"
            line = "#{line}; CyberTrain's is #{own}" if JobScan.framework_file(own) != ""
            out << line unless out.include?(line)
          end
        end
        out
      end

      # Whether some rescue_from line names a class by a String.
      def self.any?(infos, concerns)
        found = false
        infos.each { |info| found = true if strings_in?(info.callback_decls) }
        concerns.each { |c| found = true if strings_in?(c.concern_callback_decls) }
        found
      end

      def self.strings_in?(decls)
        decls.each { |d| return true if d.decl_kind == "rescue" && !strings_of(d.decl_text).empty? }
        false
      end

      def self.strings_of(text)
        names = Array.new(0) { "" }
        ModelScan.call_parts(text, "rescue_from").each do |part|
          m = part.match(STRING)
          names << (m[1].nil? ? m[2].to_s : m[1].to_s) if m
        end
        names
      end

      # `defined` counts by its end too: the name may be written inside a
      # module, or be a class of the controller.
      def self.known?(name, defined)
        return true if JobScan::CORE_ERRORS.include?(name) || RUBY.include?(name)
        return true if LIBRARIES.include?(name.split("::").first.to_s) || JobScan.framework_file(name) != ""
        return true if ACTION_CONTROLLER.include?(name) || RailsErrorNames::OWN.key?(name)

        defined.each { |d| return true if d == name || d.end_with?("::#{name}") }
        false
      end

      # The classes of the application's Ruby files, by their full names, and
      # those made with Class.new by the bare one.
      def self.defined_in(root)
        out = Array.new(0) { "" }
        %w[app lib config].each do |dir|
          Dir.glob("#{root}/#{dir}/**/*.rb").sort.each do |file|
            source = File.read(file)
            JobScan.class_definitions(file, source).each { |d| out << d.defined_name }
            source.lines.each do |line|
              m = line.match(ASSIGNED)
              out << m[1].to_s if m
            end
          end
        end
        out
      end
    end
  end
end
