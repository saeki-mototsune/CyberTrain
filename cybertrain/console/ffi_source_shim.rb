# The `ffi_source` fragments for a Fluxpinel that does not compile them
# (docs/design.md D142). Spinel compiles a fragment into the program; the
# Fluxpinel of Spinel 2026.12.14.16721 ignores it, so a function only a
# fragment defines (the SQLite adapter's statement helpers,
# cybertrain/db/sqlite_ffi.rb) raises NotImplementedError at its first
# call. Fluxpinel finds an `ffi_func` with dlsym over the whole process, so
# a shared object of those fragments, opened with `ffi_lib` before the
# application boots, supplies them.
#
# open_fragments first asks Fluxpinel itself (a probe module with a fragment of
# its own): a Fluxpinel that compiles ffi_source needs nothing, and the
# shim does nothing. Otherwise it reads the fragments of every file under
# the load path's package roots (DIR/NAME.rb beside DIR/NAME/, as
# cybertrain.rb and cybertrain/, or spinel-http.rb and spinel-http/) and
# the application's app/ and lib/, compiles each file's fragments into one
# object with the CRuby preview's FFILibrary (its cache checks, under
# tmp/cybertrain-dev/fluxpinel-ffi), and opens it. A file whose fragments
# do not compile is reported on STDERR and left out; the others still load.
#
# Fluxpinel only, as cybertrain/console/fluxpinel.rb. The scanning
# (fragments, libraries, files) is plain Ruby that CRuby runs too
# (test/cruby/console_ffi_source_shim.rb).
module Cybertrain
  module Console
    module FfiSourceShim
      # `ffi_source <<~C` (or `<<-C`, `<<C`) and its body, up to the
      # terminator alone on its line.
      FRAGMENT = /^[ \t]*ffi_source[ \t]+<<[~-]?(["']?)([A-Za-z_]\w*)\1[ \t]*\n(.*?)^[ \t]*\2[ \t]*$/m

      # `ffi_lib "name"`: a library the file's functions come from.
      LIBRARY = /^[ \t]*ffi_lib[ \t]+["']([^"']+)["']/

      # What every object starts with: the headers adapters use, and the
      # byte count of a :binstr return, which is Fluxpinel's own variable
      # (its binary exports it; Fluxpinel is built with threads). Weak, so
      # the object also opens in a process without it (the CRuby test).
      PRELUDE = <<~C
        #include <stddef.h>
        #include <stdint.h>
        #include <stdbool.h>
        #include <stdio.h>
        #include <stdlib.h>
        #include <string.h>
        #include <time.h>
        extern __thread int sp_ffi_bin_len __attribute__((weak));
      C

      # The flags an object needs beyond the preview's: macOS's linker
      # refuses an undefined symbol in a shared object (sp_ffi_bin_len,
      # which the fluxpinel binary defines) unless told to look it up when
      # the object is opened.
      # @return [Array<String>]
      def self.link_flags
        RbConfig::CONFIG["host_os"].to_s.include?("darwin") ? ["-undefined", "dynamic_lookup"] : []
      end

      # The directories under a package root that hold no program code.
      SKIPPED_PARTS = ["test", "preview"].freeze

      # The fragments of `source`, in order. A fragment whose heredoc
      # interpolates or escapes (a `#{` or a backslash) is left out, with
      # its line in `skipped`: Ruby would change its text, and reading it
      # as Ruby does is not worth it for C adapters, which have none.
      # @param source [String] a Ruby file's text
      # @param skipped [Array<Integer>] gets the line of each fragment left out
      # @return [Array<String>]
      def self.fragments(source, skipped = [])
        found = []
        source.scan(FRAGMENT) do
          match = Regexp.last_match
          body = match[3]
          if match[1] != "'" && (body.include?("\\") || body.include?("\#{"))
            skipped << (source[0, match.begin(0)].count("\n") + 1)
          else
            found << body
          end
        end
        found
      end

      # The `ffi_lib` names of `source`.
      # @param source [String]
      # @return [Array<String>]
      def self.libraries(source)
        source.scan(LIBRARY).map(&:first).uniq
      end

      # The C of one object: the prelude, then each fragment.
      # @param fragments [Array<String>]
      # @return [String]
      def self.c_source(fragments)
        PRELUDE + fragments.map { |text| "\n#{text}" }.join
      end

      # The Ruby files to read: under each package root of `load_path`
      # (DIR/NAME.rb beside the directory DIR/NAME, and that file itself),
      # and under `app_root`'s app/ and lib/. Sorted, without duplicates.
      # @param load_path [Array<String>]
      # @param app_root [String]
      # @return [Array<String>]
      def self.files(load_path, app_root)
        roots = []
        load_path.each do |dir|
          next unless File.directory?(dir)

          Dir.glob(File.join(dir, "*.rb")).each do |entry|
            tree = entry.delete_suffix(".rb")
            next unless File.directory?(tree)

            roots << [entry]
            roots << Dir.glob(File.join(tree, "**", "*.rb")).reject { |path| skipped?(path, tree) }
          end
        end
        ["app", "lib"].each do |part|
          tree = File.join(app_root, part)
          roots << Dir.glob(File.join(tree, "**", "*.rb")) if File.directory?(tree)
        end
        roots.flatten.map { |path| File.expand_path(path) }.uniq.sort
      end

      # Whether `path`, under the package tree `tree`, is in a directory
      # of SKIPPED_PARTS.
      def self.skipped?(path, tree)
        parts = path.delete_prefix("#{tree}/").split("/")
        parts.pop
        parts.any? { |part| SKIPPED_PARTS.include?(part) }
      end

      # Whether this Fluxpinel compiles an ffi_source fragment itself: a
      # function only a fragment of the probe's defines is there at its
      # first call. The probe is made here, not in the file's body, so
      # CRuby loads the file without the ffi_* methods.
      # @return [Boolean]
      def self.native_support?
        probe = Module.new do
          ffi_source "int cybertrain_console_ffi_probe(void) { return 1; }"
          ffi_func :cybertrain_console_ffi_probe, [], :int
        end
        probe.cybertrain_console_ffi_probe == 1
      rescue NotImplementedError
        false
      end

      # Opens an object of the fragments of every file `files` names, when
      # this Fluxpinel does not compile them. Returns the paths opened.
      # @param app_root [String] the application's directory
      # @return [Array<String>]
      def self.open_fragments(app_root)
        return [] if native_support?

        require "cybertrain/preview/ffi_library"
        cache = File.join(app_root, "tmp", "cybertrain-dev", "fluxpinel-ffi")
        opened = []
        files($LOAD_PATH, app_root).each do |path|
          source = File.read(path)
          next unless source.include?("ffi_source")

          skipped = []
          found = fragments(source, skipped)
          skipped.each do |line|
            warn "cybertrain console: #{path}:#{line}: an ffi_source with an escape or #{"\#{"} is not compiled"
          end
          next if found.empty?

          object = open_object(path, c_source(found), libraries(source), cache)
          opened << object unless object == ""
        end
        opened
      end

      # The object of one file's fragments, built (or found in the cache)
      # and opened; "" when it is not loaded, with a warning. A cached
      # object that does not open (damaged, or another machine's) is
      # removed and built once more, as the preview's FFILibrary.open_library
      # does.
      def self.open_object(path, source, libs, cache)
        2.times do |attempt|
          object = Preview::FFILibrary.build(source, libs, cache, link_flags)
          begin
            Loader.open(object)
            return object
          rescue StandardError, LoadError => e
            File.delete(object) if File.exist?(object)
            warn "cybertrain console: the ffi_source of #{path} is not loaded: #{e.message}" if attempt == 1
          end
        end
        ""
      rescue Preview::CompileError, Preview::CacheError => e
        warn "cybertrain console: the ffi_source of #{path} is not loaded: #{e.message}"
        ""
      end

      # `ffi_lib` with a path opens the object with RTLD_GLOBAL, so dlsym
      # finds its functions for every module's `ffi_func`.
      module Loader
        def self.open(path)
          ffi_lib path
        end
      end
    end
  end
end
