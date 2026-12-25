# The CRuby preview: the framework's own files run under CRuby instead of the
# Spinel-compiled binary, so a change can be tried without a compile. Loaded
# with `ruby -E UTF-8 -r cybertrain/preview ...`. CRuby only: nothing the
# compiler sees (cybertrain.rb, cybertrain/cli.rb, ...) may require it.
#
# What it adds is the `ffi_*` DSL on Module (cybertrain/preview/ffi.rb), which
# Spinel provides natively and which the SQLite, gzip and re-exec files use,
# the C compiler step behind it (ffi_library.rb), the failure file the dev
# supervisor reads (failure.rb), and SSL_CERT_FILE read as the compiled program
# reads it (trust_store.rb).

begin
  require "fiddle"
rescue LoadError
  raise LoadError, "the CRuby preview needs the fiddle library (it is a bundled gem since Ruby 3.5: gem install fiddle)"
end

module Cybertrain
  module Preview
    CACHE_SUBDIRECTORY = File.join("tmp", "cybertrain-dev", "ffi")

    @root = nil

    # The application's directory, where the process does not run in it
    # (cybertrain/preview/embedded.rb).
    def self.root=(directory)
      @root = directory
      ask_environments(directory)
    end

    # Defines `Cybertrain.env.staging?` for each config/environments/*.rb,
    # as gen/environments.rb does: compiled, that method exists from the
    # start, but here it would only from config/app.rb's last lines on.
    def self.ask_environments(directory)
      Dir.children(File.join(directory, "config/environments")).each do |entry|
        name = entry.delete_suffix(".rb")
        next if name == entry || !name.match?(/\A[a-z_]\w*\z/) || Environment.method_defined?("#{name}?")

        Environment.define_method("#{name}?") { self == name }
      end
    rescue SystemCallError
      nil
    end

    # Where compiled FFI libraries are kept: under {root=}'s directory or the
    # current one, so a project's cache goes with the project. Created on
    # demand, 0700, by FFILibrary.build, which also refuses one another user
    # owns or may write to.
    def self.cache_dir
      File.join(@root || Dir.pwd, CACHE_SUBDIRECTORY)
    end
  end
end

require "cybertrain/environment"
require "cybertrain/preview/ffi_library"
require "cybertrain/preview/ffi"
require "cybertrain/preview/failure"
require "cybertrain/preview/trust_store"

Cybertrain::Preview::Failure.install!
Cybertrain::Preview.ask_environments(Dir.pwd)
