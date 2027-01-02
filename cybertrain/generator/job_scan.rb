require "cybertrain/generator/source_text"
require "cybertrain/generator/source_view"
require "cybertrain/generator/controller_scan"
require "cybertrain/generator/helper_scan"
require "cybertrain/generator/model_scan"
require "cybertrain/generator/rails_errors"
require "cybertrain/generator/job_body"
require "cybertrain/generator/job_lift"
require "cybertrain/generator/job_params"

module Cybertrain
  module Gen
    # What the scan found for one job class: the class (full name), its
    # superclass's full name ("Cybertrain::Job::Base", "ActiveJob::Base",
    # "ApplicationJob" or another job class: `LeafJob < MidJob`), what its
    # body declares (JobBody), and the keyword ("module" or "class") of each
    # enclosing name segment, outermost first
    # (["module"] for Admin::ReportJob), which the emitter reopens.
    # own_name is the class's name as its line has it: "Room::DestroyJob"
    # where the file writes `class Room::DestroyJob`, which the emitter
    # writes the same way, since Room may be a class.
    class JobInfo
      attr_reader :file, :class_name, :superclass_name, :job_body, :scope_keywords, :own_name

      def initialize(file, class_name, superclass_name, job_body, scope_keywords, own_name)
        @file = file
        @class_name = class_name
        @superclass_name = superclass_name
        @job_body = job_body
        @scope_keywords = scope_keywords
        @own_name = own_name
      end
    end

    # A `class X` line somewhere under app/: its full name, file and line,
    # its superclass as written ("" without one), its indent, whether the
    # class is one line (`class X < Y; end`), the keyword of each
    # enclosing name segment (JobInfo#scope_keywords), and the name as the
    # line has it (JobInfo#own_name).
    class DefinedClass
      attr_reader :defined_name, :defined_file, :defined_line, :defined_super, :defined_indent,
                  :defined_one_line, :defined_scopes, :defined_own

      def initialize(defined_name, defined_file, defined_line, defined_super, defined_indent, defined_one_line,
                     defined_scopes, defined_own = "")
        @defined_name = defined_name
        @defined_file = defined_file
        @defined_line = defined_line
        @defined_super = defined_super
        @defined_indent = defined_indent
        @defined_one_line = defined_one_line
        @defined_scopes = defined_scopes
        @defined_own = defined_own
      end
    end

    # What the exception classes named by the declaration on line `lineno` of a
    # job's file are in full (JobScan.resolve_class).
    class JobErrorNames
      def initialize(file, lineno, origin, class_name, defined, early, base_file)
        @file = file
        @lineno = lineno
        @origin = origin
        @class_name = class_name
        @defined = defined
        @early = early
        @base_file = base_file
      end

      def full_name(written)
        JobScan.resolve_class(@file, @lineno, @origin, written, @class_name, @defined, @early, @base_file)
      end
    end

    # Reads app/jobs/**/*.rb as text (docs/design.md D51), as ComponentScan
    # reads app/components: every class that descends from
    # Cybertrain::Job::Base (directly, through ApplicationJob, or through
    # another job class: `LeafJob < MidJob`), wherever it sits in a file
    # (several per file, nested in a module or a class), with its
    # declarations (JobDeclarations), those of the concerns of
    # app/jobs/concerns it includes, and its `def` lines. The files are read
    # as JobLift leaves them: a closure is a method's name. A class that
    # descends from none of these is skipped (a helper may live there). A job
    # inherits its ancestors' declarations; a superclass must load before its
    # subclass. ApplicationJob itself is scanned but is not a job: it is not
    # registered.
    #
    # Every exception class a macro names must be defined in the program
    # before the job's class body evaluates it (spikes/NOTES.md rule 89: a
    # `rescue` arm naming an undefined qualified class is matched by its
    # last segment under Spinel and can swallow every exception): a core
    # class (CORE_ERRORS), a framework one (FRAMEWORK_ERRORS, whose file
    # the core loads or gen/app.rb requires before the jobs), or an
    # application class defined under app/models, in
    # app/jobs/application_job.rb, in the job's own file above the
    # macro, or in a file config/app.rb loads (itself and the files its
    # `require_relative` lines reach, transitively: lib/ errors, which
    # bin/<app>.rb and the test program load before gen/app.rb).
    # Anything else raises Error, naming the file when the class is
    # defined under app/ or lib/ but loads too late.
    module JobScan
      class Error < StandardError
      end

      BASE = "Cybertrain::Job::Base"
      # BASE and its other name (cybertrain/active_job.rb).
      BASES = [BASE, "ActiveJob::Base"].freeze
      CLASS_LINE = /\A\s*class\s+([A-Z][\w:]*)\s*(?:<\s*([A-Z:][\w:]*))?/
      MODULE_LINE = /\A\s*module\s+([A-Z][\w:]*)\s*(?:;|\z|#)/
      MACROS = JobLift::MACROS
      INCLUDE = /\A(?:include|prepend)[ (]\s*([A-Z:][\w:, ]*)\)?\z/

      # The class methods gen/jobs.rb writes into every job class: a job
      # may not define them itself (script/check-reserved-names keeps this
      # in step with jobs_emitter.rb).
      RESERVED_CLASS_METHODS = ["job_kind", "perform_later", "perform_now", "set", "arguments_of"]

      # Exception, StandardError and its core subclasses, which every program
      # has. Of what is no StandardError a job's policies see what run_handler
      # survives (NotImplementedError and its like).
      CORE_ERRORS = ["Exception", "NotImplementedError", "StandardError", "ArgumentError", "EncodingError", "EOFError", "FloatDomainError", "FrozenError",
                     "IndexError", "IOError", "KeyError", "NameError", "NoMethodError", "RangeError", "RegexpError",
                     "RuntimeError", "StopIteration", "ThreadError", "TypeError", "ZeroDivisionError"]

      # The framework's exception classes, whatever their names
      # (`Cybertrain::RecordNotFound` as `Cybertrain::Net::TimeoutError`): every
      # class under cybertrain/ whose ancestry reaches StandardError or
      # Exception, outside the generator and the CLI (gen and the `cybertrain`
      # command), the CRuby preview (cybertrain/preview, never compiled) and
      # the test harness (cybertrain/test.rb and cybertrain/test/, not part of
      # an application's program), each with the file under cybertrain/ that
      # defines it. The HTTP layer's are spinel-http's classes under the
      # names cybertrain/http/*.rb alias them to (docs/design.md D91): the
      # names an application writes, each with the file holding its alias.
      # Two are the package cybertrain-mailbox's (PACKAGE_ERRORS): the files
      # are not here. test/gen_jobs.rb checks the list against the source.
      FRAMEWORK_ERRORS = [
        ["Cybertrain::Assets::UnknownAsset", "assets"],
        ["Cybertrain::BlobKeyInvalid", "blob_store"],
        ["Cybertrain::BlobStore::PurgeRefused", "blob_store/orphans"],
        ["Cybertrain::BodyTooLarge", "http/request"],
        ["Cybertrain::BodyUndecodable", "http/request"],
        ["Cybertrain::Component::Unknown", "template/interpreter"],
        ["Cybertrain::Console::UnknownModel", "console"],
        ["Cybertrain::CursorInvalid", "pagination"],
        ["Cybertrain::DB::Error", "db/error"],
        ["Cybertrain::DB::Rollback", "db/error"],
        ["Cybertrain::DB::UniqueViolation", "db/error"],
        ["Cybertrain::DB::ForeignKeyViolation", "db/error"],
        ["Cybertrain::DB::Deadlock", "db/error"],
        ["Cybertrain::DB::LockTimeout", "db/error"],
        ["Cybertrain::DB::ConnectionLost", "db/error"],
        ["Cybertrain::DB::NotConnected", "db/error"],
        ["Cybertrain::DB::KeyViolation", "db/error"],
        ["Cybertrain::DB::NotNullViolation", "db/error"],
        ["Cybertrain::DB::CheckViolation", "db/error"],
        ["Cybertrain::DB::ValueTooLong", "db/error"],
        ["Cybertrain::DB::ValueOutOfRange", "db/error"],
        ["Cybertrain::DB::StatementTimeout", "db/error"],
        ["Cybertrain::DB::IsolationError", "db/error"],
        ["Cybertrain::DelegationError", "core_ext/delegation"],
        ["Cybertrain::RecordError", "db/error"],
        ["Cybertrain::DeleteRestrictionError", "model/record_errors"],
        ["Cybertrain::ValidationError", "model/record_errors"],
        ["Cybertrain::DoubleRenderError", "controller"],
        ["Cybertrain::Encryptor::Error", "encryptor"],
        ["Cybertrain::ForbiddenAttributesError", "permitted_params"],
        ["Cybertrain::HttpClient::Error", "http_client"],
        ["Cybertrain::HttpClient::TimeoutError", "http_client"],
        ["Cybertrain::HttpClient::RefusedError", "http_client"],
        ["Cybertrain::HttpClient::TLSError", "http_client"],
        ["Cybertrain::HttpClient::BlockedAddressError", "http_client"],
        ["Cybertrain::HttpClient::TooLargeError", "http_client"],
        ["Cybertrain::HttpClient::TooManyRedirectsError", "http_client"],
        ["Cybertrain::HttpClient::BadResponseError", "http_client"],
        ["Cybertrain::HttpParser::ParseError", "http/parser"],
        ["Cybertrain::InboundMail::TooLarge", "inbound_mail"],
        ["Cybertrain::InvalidAuthenticityToken", "controller"],
        ["Cybertrain::InvalidToken", "model/secure_password"],
        ["Cybertrain::Mailer::Error", "mailer"],
        ["Cybertrain::Mailer::TimeoutError", "mailer"],
        ["Cybertrain::Mailer::ConnectError", "mailer"],
        ["Cybertrain::Mailer::TLSError", "mailer"],
        ["Cybertrain::Mailbox::RoutingError", "mailbox"],
        ["Cybertrain::Mailer::ProtocolError", "mailer"],
        ["Cybertrain::Mailer::InsecureError", "mailer"],
        ["Cybertrain::Mailer::RejectedError", "mailer"],
        ["Cybertrain::Migration::IrreversibleMigration", "migration"],
        ["Cybertrain::Migration::MigrationError", "migration"],
        ["Cybertrain::Migration::SchemaUnknown", "migration"],
        ["Cybertrain::MalformedInput", "model"],
        ["Cybertrain::Job::DeserializationError", "job/arguments"],
        ["Cybertrain::Job::SerializationError", "job/arguments"],
        ["Cybertrain::MissingAttributeError", "model/record_errors"],
        ["Cybertrain::MissingFile", "controller"],
        ["Cybertrain::MissingTemplate", "rendering"],
        ["Cybertrain::MultipartHeaderTooLarge", "http/multipart_form"],
        ["Cybertrain::MultipartMalformed", "http/multipart_form"],
        ["Cybertrain::MultipartPartTooLarge", "http/multipart_form"],
        ["Cybertrain::MultipartTooManyParts", "http/multipart_form"],
        ["Cybertrain::Net::Error", "net/socket"],
        ["Cybertrain::Net::TimeoutError", "net/socket"],
        ["Cybertrain::Net::ConnectError", "net/socket"],
        ["Cybertrain::Net::TlsError", "net/socket"],
        ["Cybertrain::Net::BlockedError", "net/socket"],
        ["Cybertrain::Net::LimitError", "net/socket"],
        ["Cybertrain::Net::ProtocolError", "net/socket"],
        ["Cybertrain::Params::ParameterMissing", "params"],
        ["Cybertrain::Params::UnfilteredParameters", "params"],
        ["Cybertrain::PortInUse", "http/server"],
        ["Cybertrain::QueryInvalid", "http/query"],
        ["Cybertrain::QueryLimitExceeded", "http/query"],
        ["Cybertrain::QueryMalformed", "http/query"],
        ["Cybertrain::QueryTooDeep", "http/query"],
        ["Cybertrain::QueryTooMany", "http/query"],
        ["Cybertrain::ReadonlyAttributeError", "model/record_errors"],
        ["Cybertrain::RecordInvalid", "model/record_errors"],
        ["Cybertrain::RecordNotDestroyed", "model/record_errors"],
        ["Cybertrain::RecordNotFound", "model/record_errors"],
        ["Cybertrain::RecordNotSaved", "model/record_errors"],
        ["Cybertrain::RoutingError", "controller"],
        ["Cybertrain::Server::Rejected", "http/server"],
        ["Cybertrain::Session::CookieOverflow", "session"],
        ["Cybertrain::SoleRecordExceeded", "relation/finders"],
        ["Cybertrain::StaleObjectError", "stale_object_error"],
        ["Cybertrain::Storage::Error", "storage"],
        ["Cybertrain::StrictValidationFailed", "errors"],
        ["Cybertrain::Template::SyntaxError", "template/ast"],
        ["Cybertrain::Template::RuntimeError", "template/ast"],
        ["Cybertrain::Template::UnknownCall", "template/ast"],
        ["Cybertrain::Template::CallSyntaxError", "template/ast"],
        ["Cybertrain::Template::MissingTemplate", "template/engine"],
        ["Cybertrain::TooManyRequests", "controller"],
        ["Cybertrain::UnknownAttributeError", "model/record_errors"],
        ["Cybertrain::UnknownCallback", "controller"],
        ["Cybertrain::UnknownFormat", "controller"],
        ["Cybertrain::UnsafeRedirectError", "redirect_target"],
        ["Cybertrain::UnsupportedMediaType", "http/multipart_form"],
        ["Cybertrain::Views::NoRoutes", "views"],
        ["Cybertrain::Views::OutsideRequest", "template/interpreter"],
        ["Cybertrain::WebSocket::Error", "websocket/frame"],
        ["Cybertrain::WebSocket::TimeoutError", "websocket/frame"],
        ["Cybertrain::WebSocket::RefusedError", "websocket/frame"],
        ["Cybertrain::WebSocket::TLSError", "websocket/frame"],
        ["Cybertrain::WebSocket::BlockedAddressError", "websocket/frame"],
        ["Cybertrain::WebSocket::HandshakeError", "websocket/frame"],
        ["Cybertrain::WebSocket::ProtocolError", "websocket/frame"],
        ["Cybertrain::WebSocket::InvalidTextError", "websocket/frame"],
        ["Cybertrain::WebSocket::TooLargeError", "websocket/frame"],
        ["Cybertrain::WebSocket::ClosedError", "websocket/frame"],
        ["Cybertrain::WebSocket::OutboxFullError", "websocket/frame"],
        ["Enumerable::SoleItemExpectedError", "core_ext/enumerable"],
        ["I18n::InvalidLocale", "i18n"],
        ["I18n::MissingInterpolationArgument", "i18n"],
        ["I18n::MissingTranslationData", "i18n"]
      ]

      # Those of FRAMEWORK_ERRORS that a package defines, each with the
      # subsystem it belongs to (FeatureCatalog::ROWS): a job that names one
      # needs the package (Extensions.missing).
      PACKAGE_ERRORS = [
        ["Cybertrain::InboundMail::TooLarge", "mailbox"],
        ["Cybertrain::Mailbox::RoutingError", "mailbox"]
      ]

      # The files of FRAMEWORK_ERRORS that `require "cybertrain/core"` (and so
      # `require "cybertrain"`) already loads, directly or through the files it
      # requires: gen/app.rb writes no require for them. The others (the
      # mailer, HttpClient, Net, the WebSocket frame) gen/app.rb requires
      # before the jobs. test/gen_jobs.rb checks this against core.rb.
      PRELOADED_FILES = [
        "assets", "blob_store", "console", "controller", "core_ext/delegation",
        "core_ext/enumerable", "db/error", "encryptor", "errors",
        "http/multipart_form", "http/parser", "http/query", "http/request", "http/server", "i18n",
        "migration", "model", "model/record_errors", "model/secure_password", "pagination", "params",
        "permitted_params", "redirect_target", "relation/finders", "rendering", "session", "stale_object_error",
        "template/ast", "template/engine", "template/interpreter",
        "views"
      ]

      # The file (under cybertrain/, without .rb) defining a framework
      # exception class; "" for any other name.
      def self.framework_file(name)
        FRAMEWORK_ERRORS.each { |pair| return pair[1] if pair[0] == name }
        ""
      end

      # The framework files gen/app.rb must require for the jobs'
      # policies (PRELOADED_FILES left out), each once, sorted.
      def self.framework_files(infos)
        files = Array.new(0) { "" }
        infos.each do |info|
          error_names(info).each do |name|
            file = framework_file(name)
            next if file == "" || files.include?(file) || PRELOADED_FILES.include?(file)

            files << file
          end
        end
        files.sort
      end

      # The full names of the exception classes the job's policies name.
      def self.error_names(info)
        names = Array.new(0) { "" }
        info.job_body.policies.each { |policy| policy.policy_errors.each { |name| names << name } }
        names
      end

      # A JobInfo with nothing in it (class_name ""): a typed placeholder.
      def self.empty_info
        JobInfo.new("", "", "", JobBody.new, Array.new(0) { "" }, "")
      end

      # The text of a file of app/jobs as the scan reads it.
      def self.job_text(path)
        JobLift.lifted(path, SourceText.ruby_text(path)).lift_text
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Every job class under dir (app/jobs), in load order:
      # application_job.rb first, then the other files in path order, each
      # file's classes in line order.
      def self.scan_dir(dir)
        infos = Array.new(0) { empty_info }
        jobs = SourceText.ruby_files(dir)
        return infos if jobs.empty?

        app = File.dirname(dir)
        root = File.dirname(app)
        base_file = "#{dir}/application_job.rb"
        early = SourceText.ruby_files("#{app}/models")
        config_files(root).each { |path| early << path unless early.include?(path) }
        sources = SourceText.ruby_files(app)
        (SourceText.ruby_files("#{root}/lib") + early).each { |path| sources << path unless sources.include?(path) }
        defined = Array.new(0) { empty_class }
        sources.each do |path|
          text = jobs.include?(path) ? job_text(path) : SourceText.ruby_text(path)
          class_definitions(path, text).each { |d| defined << d }
        end
        ordered = Array.new(0) { "" }
        ordered << base_file if jobs.include?(base_file)
        jobs.each { |path| ordered << path unless path == base_file || JobLift.concern?(path) }
        names = Array.new(0) { "" }
        concerns = Array.new(0) { JobBody.new }
        jobs.each do |path|
          next unless JobLift.concern?(path)

          names << concern_name(path, "#{dir}/concerns/")
          concerns << scan_concern(path, names.last.to_s, defined, early, base_file)
        end
        spans = Array.new(0) { empty_class }
        ordered.each { |path| defined.each { |d| spans << d if d.defined_file == path } }
        parents = job_parents(spans)
        spans.each_with_index do |d, i|
          check_parent(d, spans, parents[i], ordered)
          next if parents[i] == ""

          view = job_view(d.defined_file, job_text(d.defined_file))
          body = JobBody.new
          read_body(body, view, d, names, concerns, defined, early, base_file) unless d.defined_one_line
          infos << JobInfo.new(d.defined_file, d.defined_name, parents[i], body, d.defined_scopes, d.defined_own)
        end
        ordered.each { |path| refuse_outside(path, job_view(path, job_text(path))) }
        infos.each do |info|
          next if base_only?(info, infos) || inherits_perform?(info, infos)

          message = "#{info.file}: #{info.class_name} defines no perform; a job class needs one " \
                    "(Cybertrain::Job::Base#perform raises NotImplementedError)"
          raise Error, message
        end
        infos
      end

      # SourceView's refusal as an Error of this scan.
      def self.job_view(file, source)
        SourceView.of(file, source)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Raises Error for a macro outside every class of a job file, where
      # scan_body does not look, and for one on a `class` line (D190).
      def self.refuse_outside(file, view)
        spans = Unread.class_spans(view)
        at = Unread.outside_line(view, MACROS, spans)
        unless at == 0
          macro = Unread.macro_at(view.codes[at - 1].to_s.strip, MACROS)
          raise Error, "#{file}:#{view.origin_of(at)}: " + Unread.outside_text(view, macro)
        end
        spans.each do |span|
          hidden = Unread.hidden_macro(view.codes[span.span_first - 1].to_s.strip, MACROS, false)
          raise Error, "#{file}:#{view.origin_of(span.span_first)}: " + Unread.hidden_text(hidden) if hidden != ""
        end
        nil
      end

      # Whether the class is only there for others to inherit from, so that
      # nothing is generated for it: ApplicationJob, and a class without a
      # perform that another job inherits from.
      def self.base_only?(info, infos)
        return true if info.class_name == "ApplicationJob"
        return false if inherits_perform?(info, infos)

        infos.any? { |other| ancestors(other, infos).any? { |a| a.class_name == info.class_name } }
      end

      # The classes that can be queued.
      # @param infos [Array<JobInfo>]
      # @return [Array<String>]
      def self.queued_names(infos)
        infos.reject { |info| base_only?(info, infos) }.map { |info| info.class_name }
      end

      # Whether the job or one of its ancestors defines perform.
      def self.inherits_perform?(info, infos)
        return true if info.job_body.has_perform

        ancestors(info, infos).each { |a| return true if a.job_body.has_perform }
        false
      end

      # The files that load before gen/app.rb: config/app.rb (bin/<app>.rb
      # and the test program require it first) and every file its
      # `require_relative "<literal>"` lines reach, transitively, as
      # "<root>/<path>.rb"; files outside root and files that do not exist
      # are left out. [] without config/app.rb.
      def self.config_files(root)
        reached_files(root, "config/app.rb").map { |rel| "#{root}/#{rel}" }
      end

      # The file `first` and those its `require_relative` lines reach, as
      # config_files reads them, relative to root; [] without the file. What
      # lies below `skipped` ("gen/") is neither listed nor followed.
      # @return [Array<String>]
      def self.reached_files(root, first, skipped = "")
        rels = Array.new(0) { "" }
        rels << first if File.file?("#{root}/#{first}")
        i = 0
        while i < rels.size
          rel = rels[i]
          i += 1
          SourceText.ruby_text("#{root}/#{rel}").each_line do |raw|
            target = required_relative(raw.strip)
            next if target == ""

            resolved = SourceText.normalize_path("#{File.dirname(rel)}/#{target}")
            resolved = "#{resolved}.rb" unless resolved.end_with?(".rb")
            next if skipped != "" && resolved.start_with?(skipped)
            next if resolved.start_with?("../") || rels.include?(resolved) || !File.file?("#{root}/#{resolved}")

            rels << resolved
          end
        end
        rels
      end

      # The target of a `require_relative "<literal>"` line (a comment may
      # follow), "" for any other line.
      def self.required_relative(line)
        key = "require_relative"
        return "" unless line.start_with?(key)

        rest = line[key.size, line.size - key.size].to_s
        return "" unless rest.start_with?(" ") || rest.start_with?("(")

        rest = rest.lstrip
        paren = rest.start_with?("(")
        rest = rest[1, rest.size - 1].to_s.lstrip if paren
        size = ModelScan.literal_size(rest)
        return "" if size < 3 || !ModelScan.quoted_literal?(rest)

        tail = rest[size, rest.size - size].to_s.strip
        if paren
          return "" unless tail.start_with?(")")

          tail = tail[1, tail.size - 1].to_s.strip
        end
        return "" unless tail == "" || tail.start_with?("#")

        ModelScan.literal_text(rest[0, size].to_s)
      end

      # A DefinedClass with nothing in it: a typed placeholder.
      def self.empty_class
        DefinedClass.new("", "", 0, "", 0, false, Array.new(0) { "" })
      end

      # The job classes `info` inherits from, nearest first (ApplicationJob
      # included); Cybertrain::Job::Base is not in the list.
      def self.ancestors(info, infos)
        out = Array.new(0) { empty_info }
        name = info.superclass_name
        while !BASES.include?(name) && out.size < infos.size
          found = false
          infos.each do |other|
            next unless other.class_name == name

            out << other
            name = other.superclass_name
            found = true
            break
          end
          break unless found
        end
        out
      end

      # Per span, the full name of its superclass when it is a job class
      # (BASE, or another span that is one), else "": repeated until
      # nothing changes, so a grandchild is found whatever the order.
      def self.job_parents(spans)
        parents = Array.new(0) { "" }
        spans.each { parents << "" }
        changed = true
        while changed
          changed = false
          spans.each_with_index do |d, i|
            next unless parents[i] == ""

            parent = job_parent(d, spans, parents)
            next if parent == ""

            parents[i] = parent
            changed = true
          end
        end
        parents
      end

      # The superclass of span `d` as a job class's full name, or "": the
      # name as written, looked up from d's innermost namespace out.
      def self.job_parent(d, spans, parents)
        written = d.defined_super
        return "" if written == ""

        name = written.start_with?("::") ? written[2, written.size - 2].to_s : written
        return name if BASES.include?(name)

        lexical_candidates(written, d.defined_name).each do |candidate|
          spans.each_with_index do |other, j|
            next unless other.defined_name == candidate

            return parents[j] == "" ? "" : candidate
          end
        end
        ""
      end

      # The full names `written` may mean inside class `class_name`,
      # innermost first (`Stuck` in Admin::ReportJob: Admin::ReportJob::Stuck,
      # Admin::Stuck, Stuck); only itself when it starts with `::`.
      def self.lexical_candidates(written, class_name)
        top = written.start_with?("::")
        name = top ? written[2, written.size - 2].to_s : written
        candidates = Array.new(0) { "" }
        unless top
          scopes = class_name.split("::")
          scopes.pop
          while scopes.size > 0
            candidates << "#{scopes.join("::")}::#{name}"
            scopes.pop
          end
        end
        candidates << name
        candidates
      end

      # Refuses a class written `< ApplicationJob` when no ApplicationJob
      # is defined, and a job whose job superclass loads after it.
      def self.check_parent(d, spans, parent, ordered)
        written = d.defined_super
        if parent == "" && (written == "ApplicationJob" || written == "::ApplicationJob")
          spans.each { |other| return nil if other.defined_name == "ApplicationJob" }
          message = "#{d.defined_file}:#{d.defined_line}: #{d.defined_name} inherits ApplicationJob, " \
                    "which app/jobs/application_job.rb does not define"
          raise Error, message
        end
        return nil if parent == "" || BASES.include?(parent)

        spans.each do |p|
          next unless p.defined_name == parent
          return nil if p.defined_file == d.defined_file && p.defined_line < d.defined_line
          if p.defined_file != d.defined_file && ordered.index(p.defined_file).to_i < ordered.index(d.defined_file).to_i
            return nil
          end

          message = "#{d.defined_file}:#{d.defined_line}: #{written} is defined in #{p.defined_file}, which does not load " \
                    "before this job -- define it in app/jobs/application_job.rb, above it in this file, " \
                    "or in a file that sorts before this one"
          raise Error, message
        end
        nil
      end

      # The module a concern's path asks for: "Smtp::Retries" for
      # smtp/retries.rb.
      def self.concern_name(path, dir) = Inflector.camelize(path.delete_prefix(dir).delete_suffix(".rb"))

      # What the concern `name` declares in its `included do` and defines.
      def self.scan_concern(path, name, defined, early, base_file)
        view = job_view(path, job_text(path))
        body = JobBody.new
        d = DefinedClass.new(name, path, 0, "", -1, false, Array.new(0) { "" })
        view.codes.each_with_index do |code, i|
          line = code.strip
          if code.match?(JobLift::INCLUDED)
            block = DefinedClass.new(name, path, i + 1, "", SourceText.indent_of(code), false, Array.new(0) { "" })
            read_body(body, view, block, Array.new(0) { "" }, Array.new(0) { body }, defined, early, base_file)
          elsif code.match?(JobLift::CLASS_METHODS)
            body.class_modules << name
          elsif line.start_with?("def ")
            read_def(body, view, d, i, line)
          end
        end
        body
      end

      # Reads the body of job class `d` into `body`: its declarations and
      # methods, with nested classes, modules and method bodies skipped (a
      # nested job class is a span of its own).
      def self.read_body(body, view, d, names, concerns, defined, early, base_file)
        file = d.defined_file
        skip_indent = -1
        def_indent = -1
        limited = 0
        i = d.defined_line
        while i < view.codes.size
          code = view.codes[i].to_s
          at = i
          i += 1
          line = code.strip
          next if line == ""

          indent = SourceText.indent_of(code)
          if skip_indent >= 0
            skip_indent = -1 if indent == skip_indent && SourceText.closing_end?(line)
            next
          end
          break if indent <= d.defined_indent && SourceText.closing_end?(line)

          place = "#{file}:#{view.origin_of(at + 1)}"
          macro = Unread.macro_at(line, MACROS)
          if def_indent >= 0
            raise Error, "#{place}: " + Unread.swallowed_text(macro) if macro != "" && indent <= def_indent

            def_indent = -1 if indent == def_indent && SourceText.closing_end?(line)
            next
          end
          hidden = macro == "" ? Unread.hidden_macro(line, MACROS, true) : ""
          raise Error, "#{place}: " + Unread.hidden_text(hidden) if hidden != ""

          if SourceText.opens_block?(line)
            skip_indent = indent unless SourceText.one_line_block?(line)
            next
          end
          if macro != ""
            last = view.statement_end(at)
            i = last + 1
            if macro == "limits_concurrency"
              if limited > 0
                raise Error, "#{place}: limits_concurrency is declared twice (first on line #{view.origin_of(limited)})"
              end
              limited = at + 1
            end
            errors = JobErrorNames.new(file, at + 1, view.origin_of(at + 1), d.defined_name, defined, early, base_file)
            declare(body, macro, view.text_of(at, last), view.code_of(at, last), place, errors)
            next
          end
          included = line.match(INCLUDE)
          unless included.nil?
            included[1].to_s.split(",").each do |written|
              lexical_candidates(written.strip, "#{d.defined_name}::_").each do |name|
                k = names.index(name)
                next if k.nil?

                body.absorb(concerns[k])
                break
              end
            end
            next
          end
          read_def(body, view, d, at, line)
          def_indent = indent if ModelScan.def_opens_body?(line)
        end
        nil
      end

      def self.declare(body, macro, text, code, place, errors)
        JobDeclarations.read_declaration(body, macro, text, code, place, errors)
      rescue ArgumentError => e
        raise Error, e.message
      end

      # Notes the method that line `at` (an index) defines, if it does.
      def self.read_def(body, view, d, at, line)
        file = d.defined_file
        reserved_class_method!(file, line, view.origin_of(at + 1))
        name = ModelScan.def_name(line)
        return nil if name == ""

        # A parameter list may go on over the next lines.
        text = view.lines[at].to_s.strip
        k = at + 1
        while HelperScan.open_parens(text) > 0 && k < view.lines.size
          text = "#{text} #{view.lines[k].to_s.strip}"
          k += 1
        end
        rest = text.delete_prefix("def").lstrip.delete_prefix(name)
        body.job_methods[name] = rest.start_with?("(") ? HelperScan.inside_parens(rest) : JobParams.bare_list(rest)
        return nil unless name == "perform"

        body.has_perform = true
        body.perform_params = perform_params(file, view.origin_of(at + 1), text)
        nil
      end

      # JobParams' refusal as an Error of this scan.
      def self.perform_params(file, lineno, text)
        JobParams.params_in(text)
      rescue ArgumentError => e
        raise Error, "#{file}:#{lineno}: #{e.message}"
      end

      # The parameters `perform` of the job takes: its own, or the nearest
      # ancestor's.
      def self.params_of(info, infos)
        return info.job_body.perform_params if info.job_body.has_perform

        ancestors(info, infos).each { |a| return a.job_body.perform_params if a.job_body.has_perform }
        JobParams.none
      end

      # A class's full name, and its name as its line has it.
      class WrittenName
        attr_reader :full_name, :own_name

        def initialize(full_name, own_name)
          @full_name = full_name
          @own_name = own_name
        end
      end

      def self.class_names(root)
        scan_dir("#{root}/app/jobs").map { |info| WrittenName.new(info.class_name, info.own_name) } +
          concern_names("#{root}/app/jobs/concerns")
      end

      # The modules `module Mailers::Unsubscribable` that the files of a
      # directory of concerns open.
      def self.concern_names(dir)
        names = Array.new(0) { WrittenName.new("", "") }
        SourceText.ruby_files(dir).each do |path|
          SourceText.ruby_text(path).lines.each do |line|
            m = line.match(/\Amodule\s+([A-Z]\w*(?:::[A-Z]\w*)+)/)
            names << WrittenName.new(m[1].to_s, m[1].to_s) unless m.nil?
          end
        end
        names
      end

      # The namespaces that `class Bot::WebhookJob` names and no file under
      # app/ or lib/ defines, outermost first: gen/app.rb opens each as a
      # module before the files that name it, as Rails' loader makes one of
      # the directory app/jobs/bot. `classes`: the jobs and the
      # mailers, and their concerns.
      def self.missing_namespaces(root, classes)
        wanted = Array.new(0) { "" }
        classes.each do |written|
          parts = written.full_name.split("::")
          own = written.own_name.split("::").size
          (parts.size - own + 1...parts.size).each do |size|
            name = parts[0, size].join("::")
            wanted << name unless wanted.include?(name)
          end
        end
        return wanted if wanted.empty?

        defined = Array.new(0) { "" }
        paths = SourceText.ruby_files("#{root}/app") + SourceText.ruby_files("#{root}/lib") + config_files(root)
        paths.each do |path|
          namespace_names(SourceText.ruby_text(path)).each { |name| defined << name }
        end
        missing = wanted.reject { |name| defined.include?(name) }
        missing.each do |name|
          parent = name.split("::")[0...-1].join("::")
          next if parent == "" || missing.include?(parent)

          message = "a job or a mailer is named in #{name}, which nothing defines; write `module #{name.split("::").last}; end` in #{parent}"
          raise Error, message
        end
        missing
      end

      # The full names of the modules and classes a file opens.
      def self.namespace_names(source)
        out = Array.new(0) { "" }
        names = Array.new(0) { "" }
        indents = Array.new(0) { 0 }
        CodeView.of(source).codes.each do |raw|
          line = raw.strip
          next if line == ""

          indent = SourceText.indent_of(raw)
          if !indents.empty? && indent <= indents.last && SourceText.closing_end?(line)
            names.pop
            indents.pop
            next
          end
          found = raw.match(/\A\s*(?:module|class)\s+([A-Z][\w:]*)/)
          next if found.nil?

          full = (names + [found[1].to_s]).join("::")
          out << full
          next if SourceText.one_line_block?(line)

          names << found[1].to_s
          indents << indent
        end
        out
      end

      # Refuses `def self.<name>` for a class method gen/jobs.rb writes.
      def self.reserved_class_method!(file, line, lineno)
        return nil unless line.start_with?("def self.")

        name = ModelScan.word_at(line, 9)
        return nil unless RESERVED_CLASS_METHODS.include?(name)

        message = "#{file}:#{lineno}: #{name} is generated into every job class (gen/jobs.rb); give the method another name"
        raise Error, message
      end

      # "A::B" or "::A": segments that are constant names.
      def self.constant_path?(text)
        body = text.start_with?("::") ? text[2, text.size - 2].to_s : text
        return false if body == ""

        body.split("::", -1).each { |seg| return false unless ModelScan.constant_name?(seg) }
        true
      end

      # The full name of the class `written` names on line `lineno` of `file`
      # (`origin` in the file as the application has it) inside the class
      # `class_name`, looked up as Ruby does from the innermost namespace out
      # ("Stuck" in NestedJob is NestedJob::Stuck when that is defined),
      # accepting only a class that loads before the job's body (see the
      # module comment).
      def self.resolve_class(file, lineno, origin, written, class_name, defined, early, base_file)
        name = written.start_with?("::") ? written[2, written.size - 2].to_s : written
        candidates = lexical_candidates(written, "#{class_name}::_")
        candidates.each do |candidate|
          return candidate if candidate == name && (CORE_ERRORS.include?(name) || framework_file(name) != "")
          return RailsErrorNames::OWN.fetch(name, "") if candidate == name && RailsErrorNames::OWN.key?(name)

          elsewhere = ""
          defined.each do |d|
            next unless d.defined_name == candidate
            return candidate if loads_before?(d, file, lineno, early, base_file)

            elsewhere = d.defined_file if elsewhere == ""
          end
          next if elsewhere == ""

          message = "#{file}:#{origin}: #{written} is defined in #{elsewhere}, which does not load before this job -- " \
                    "define it in app/models, app/jobs/application_job.rb or this file, " \
                    "or require_relative its file from config/app.rb"
          raise Error, message
        end
        missing = RailsErrors.missing(name)
        missing = "#{written} is not a class this program defines (spikes/NOTES.md rule 89)" if missing == ""
        raise Error, "#{file}:#{origin}: #{missing}"
      end

      # Whether the class line `d` has run when line `lineno` of `file`
      # (a job's macro) is evaluated: config/app.rb and what it requires
      # load first, then gen/app.rb loads app/models, then
      # application_job.rb, then the other jobs (`early` is the first two).
      def self.loads_before?(d, file, lineno, early, base_file)
        return true if early.include?(d.defined_file)
        return d.defined_line < lineno if d.defined_file == file
        return true if d.defined_file == base_file

        false
      end

      # Every `class X` line of a file with its full name (the enclosing
      # `module` / `class` lines by indentation), its superclass as written
      # and the keyword of each enclosing segment, skipping those inside a
      # `class << self`.
      def self.class_definitions(file, source)
        out = Array.new(0) { empty_class }
        names = Array.new(0) { "" }
        keywords = Array.new(0) { "" }
        indents = Array.new(0) { 0 }
        lineno = 0
        CodeView.of(source).codes.each do |raw|
          lineno += 1
          line = raw.strip
          next if line == ""

          indent = SourceText.indent_of(raw)
          if !indents.empty? && indent <= indents.last && SourceText.closing_end?(line)
            names.pop
            keywords.pop
            indents.pop
            next
          end
          one_line = SourceText.one_line_block?(line)
          if line.start_with?("class <<") || line.start_with?("class<<")
            unless one_line
              names << "<<"
              keywords << "class"
              indents << indent
            end
            next
          end
          mm = raw.match(MODULE_LINE)
          cm = mm.nil? ? raw.match(CLASS_LINE) : nil
          next if mm.nil? && cm.nil?

          own = mm.nil? ? cm[1].to_s : mm[1].to_s
          if mm.nil? && !names.include?("<<")
            scopes = Array.new(0) { "" }
            (names + [own]).each_with_index do |n, k|
              segs = n.split("::")
              segs.each_with_index do |_seg, m|
                last_of_entry = m == segs.size - 1
                next if k == names.size && last_of_entry

                scopes << (last_of_entry ? keywords[k].to_s : "module")
              end
            end
            out << DefinedClass.new((names + [own]).join("::"), file, lineno, cm[2].to_s, indent, one_line, scopes, own)
          end
          next if one_line

          names << own
          keywords << (mm.nil? ? "class" : "module")
          indents << indent
        end
        out
      end
    end
  end
end
