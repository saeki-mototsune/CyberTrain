# The compile step of `cybertrain build --static` and `--target=`: the application, by the
# target's Spinel and C compiler (StaticToolchain), into
# build/static/TARGET/NAME. Build.run does the rest as for any build: gen
# before and after it, and dist/.
#
# spinel is called with the words `spin flags` prints, those `spin build`
# compiles with, because `spin build` writes build/bin/NAME and takes the
# binary it finds there for its own: a static one there would be what the
# next `cybertrain build` or `spin run` ships. The objects of the packages'
# C, and zig's cache, have directories of their own too.
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "cybertrain/licenses"
require "cybertrain/shell"
require "cybertrain/cli/static_toolchain"
require "cybertrain/cli/templates"
require "cybertrain/cli/tool_binary"

module Cybertrain
  module CLI
    module StaticBuild
      # Why the application in root cannot be built statically, or "".
      def self.problem(root)
        allocator = manifest_allocator(root)
        return "" if allocator == "" || allocator == "system"

        "a static binary cannot have allocator = \"#{allocator}\" (spin.toml): it holds no such library; " \
          "comment the line out to build with --static or --target"
      end

      # Why the native code the application needs cannot be linked, or "": a
      # package with a C extension (what spin's own cext_flags looks for), or
      # a `require "ffi"` that bin/name.rb reaches. Neither has a runtime in
      # a static build, and Spinel would compile the second to something
      # else with a note. Needs spin (Toolchain.ensure!), not the static
      # toolchain.
      def self.native_problem(root, name)
        dirs = ToolBinary.load_path(root, ToolBinary.spin_flags_in(root))
        base = File.expand_path(root)
        dirs.each do |dir|
          next if dir == base || !c_extension?(dir)

          return "a static binary cannot have #{package_name(dir)} (#{dir}): it is a C extension, " \
                 "which such a binary has no runtime for"
        end
        ToolBinary.sources("#{base}/bin/#{name}.rb", dirs).files.each do |path|
          next unless requires_ffi?(path)

          return "a static binary cannot have \"ffi\", which #{path} requires: it calls shared libraries " \
                 "opened at run time"
        end
        ""
      end

      def self.c_extension?(dir)
        manifest = "#{dir}/spin.toml"
        return true if File.file?(manifest) && File.read(manifest).match?(/^\s*\[\[\s*cext\s*\]\]/)

        !Dir.glob("#{dir}/ext/**/extconf.rb").empty?
      end

      def self.requires_ffi?(path)
        return false unless File.file?(path)

        File.binread(path).split("\n").each do |line|
          break if line == "__END__"
          return true if ToolBinary.requirement(line) == "Rffi"
        end
        false
      end

      # spin.toml's [package] allocator, "" when it names none.
      def self.manifest_allocator(root)
        path = "#{root}/spin.toml"
        return "" unless File.file?(path)

        found = ""
        in_package = false
        File.read(path).each_line do |line|
          text = line.strip
          in_package = text.start_with?("[package]") if text.start_with?("[")
          next unless in_package

          match = text.match(/\Aallocator\s*=\s*["']([^"']*)["']/)
          found = match[1].to_s unless match.nil?
        end
        found
      end

      # Where the compile step writes, below the application.
      def self.dir(target)
        "build/static/#{target}"
      end

      def self.binary(root, name, target)
        "#{root}/#{dir(target)}/#{name}"
      end

      # The variables a compiler reads that are about this machine: its
      # headers and libraries are for another C library.
      CLEARED = "unset #{StaticToolchain::HOST_VARIABLES.join(" ")}"

      # What the step's shell needs: the target's compiler, the words of
      # word_file for it, and caches apart from those of ordinary builds.
      # pkg-config finds nothing of this machine: its libraries are for
      # another C library.
      def self.environment(prefix, out)
        [
          "CC=#{prefix}/bin/cc",
          "#{StaticToolchain::WORDS_ENV}=#{Shell.quote("#{out}/cc.words")}",
          "#{StaticToolchain::CACHE_ENV}=#{Shell.quote("#{out}/cache")}",
          "SPIN_NATIVE_CACHE=#{prefix}/packages",
          "PKG_CONFIG_LIBDIR=#{prefix}/lib/pkgconfig PKG_CONFIG_PATH="
        ].join(" ")
      end

      # Compiles the application; true when binary(root, name, target) is
      # the new one.
      def self.compile(root, name, target, runner, desktop = false)
        prefix = StaticToolchain.prefix(target)
        base = File.realpath(root)
        out = "#{base}/#{dir(target)}"
        Templates.mkdir_p(out)
        binary = "#{out}/#{name}"
        File.delete(binary) if File.exist?(binary)
        begin
          maps = prefix_maps(base, ToolBinary.load_path(root, ToolBinary.spin_flags_in(root)), prefix)
          return false unless mappable?(maps)

          File.write("#{out}/cc.words", c_words(maps))
          File.write("#{out}/paths.txt", maps.map { |map| "#{map}\n" }.join)
          File.write("#{out}/paths.pl", REST_OF_PATHS)
          File.write("#{out}/paths.sh", rest_script(out))
          Templates.mkdir_p("#{out}/ruby/cybertrain")
          File.write("#{out}/ruby/#{PARTS}", parts_source(prefix, target, desktop ? name : ""))
          flags = spin_words(base, environment(prefix, out), prefix)
          return false if flags == ""

          File.write("#{out}/build.sh", script(base, name, target, flags, maps))
          runner.run_step(root, "sh #{dir(target)}/build.sh") && File.file?(binary) && static?(binary, "#{dir(target)}/#{name}", target)
        ensure
          # What zig keeps of each compile: hundreds of megabytes that the
          # next build, whose C differs, does not use.
          system("rm -rf #{Shell.quote("#{out}/cache")}")
        end
      end

      # Whether the binary at path is what a static build promises: a program
      # for the target that asks for nothing its machine may not have.
      # Explains, by name, when it is not.
      def self.static?(path, name, target)
        bytes = File.binread(path)
        problem = StaticToolchain.macos?(target) ? macho_problem(bytes, target) : dynamic_problem(bytes, target)
        return true if problem == ""

        puts "error: #{name} is not static: #{problem}"
        false
      end

      # Why bytes, a program file, are not a static one's, or "". A program
      # header of type PT_INTERP names the loader (ld.so) that finds the
      # shared libraries. Every target is 64-bit and little-endian.
      def self.dynamic_problem(bytes, target)
        unless bytes.bytesize > 64 && bytes.byteslice(0, 6) == "\x7fELF\x02\x01".b
          return "it is not a 64-bit ELF program"
        end
        return "it is for another CPU" unless little_endian(bytes, 18, 2) == (target.start_with?("aarch64") ? 183 : 62)

        table = little_endian(bytes, 32, 8)
        size = little_endian(bytes, 54, 2)
        count = little_endian(bytes, 56, 2)
        return "its program headers cannot be read" if count == 0 || table + size * count > bytes.bytesize

        i = 0
        while i < count
          return "it asks for a dynamic loader" if little_endian(bytes, table + size * i, 4) == PT_INTERP

          i += 1
        end
        ""
      end

      PT_INTERP = 3

      # The same for macOS, where a program is a Mach-O file and always asks
      # for the system's library: any library outside /usr/lib/ and
      # /System/Library/ is one a Mac may not have. The load commands follow
      # a header of 32 bytes; one that names a library has its text's offset
      # at 8.
      # For thread-local data see StaticToolchain::THREAD_DATA.
      def self.macho_problem(bytes, target)
        return "it is not a 64-bit Mach-O program" unless bytes.bytesize > 32 && bytes.byteslice(0, 4) == "\xcf\xfa\xed\xfe".b

        cpu = target.start_with?("aarch64") ? 0x0100000c : 0x01000007
        return "it is for another CPU" unless little_endian(bytes, 4, 4) == cpu

        count = little_endian(bytes, 16, 4)
        at = 32
        i = 0
        while i < count
          size = little_endian(bytes, at + 4, 4)
          return "its load commands cannot be read" if size < 8 || at + size > bytes.bytesize

          if LOAD_LIBRARY.include?(little_endian(bytes, at, 4))
            offset = little_endian(bytes, at + 8, 4)
            library = bytes.byteslice(at + offset, size - offset).to_s.split("\0".b)[0].to_s
            return "it asks for #{library}" unless library.start_with?("/usr/lib/") || library.start_with?("/System/Library/")
          end
          if little_endian(bytes, at, 4) == LOAD_SEGMENT && size >= 72 && thread_data_start(bytes, at) % 16 != 0
            return "its thread-local data does not start at a multiple of 16"
          end

          at += size
          i += 1
        end
        ""
      end

      # The address of the first thread-local variable of the segment whose
      # command is at, 0 without one: in its first section of them, each
      # described by 80 bytes after the segment's 72, with the name first and
      # the address at 32. (__thread_vars is only the list of them.)
      def self.thread_data_start(bytes, at)
        sections = little_endian(bytes, at + 64, 4)
        k = 0
        while k < sections
          section = at + 72 + (k * 80)
          name = bytes.byteslice(section, 16).to_s.delete("\0".b)
          return little_endian(bytes, section + 32, 8) if name == "__thread_data" || name == "__thread_bss"

          k += 1
        end
        0
      end

      LOAD_SEGMENT = 0x19
      # LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB, LC_LAZY_LOAD_DYLIB.
      LOAD_LIBRARY = [0xc, 0x80000018, 0x8000001f, 0x20].freeze

      def self.little_endian(bytes, at, width)
        value = 0
        i = width - 1
        while i >= 0
          value = value * 256 + bytes.getbyte(at + i).to_i
          i -= 1
        end
        value
      end

      # `spin flags` of the target's Spinel, which first compiles the C the
      # packages carry; "" when it fails (it said why).
      def self.spin_words(base, env, prefix)
        `cd #{Shell.quote(base)} && #{CLEARED} && #{env} #{prefix}/spinel/spin flags`.strip
      end

      # The step as a script, which can be read and run again.
      def self.script(base, name, target, flags, maps)
        prefix = StaticToolchain.prefix(target)
        out = "#{base}/#{dir(target)}"
        words = maps.map { |map| "--file-prefix-map #{Shell.quote(map)}" }.join(" \\\n  ")
        "# Written by `cybertrain build`: compiles bin/#{name}.rb for #{target}.\n" \
          "#{CLEARED}\nexport #{environment(prefix, out)} SPINEL_SKIP_BUILD_IF=#{Shell.quote("#{out}/paths.sh")}\n" \
          "exec #{prefix}/spinel/spinel #{Shell.quote("#{base}/bin/#{name}.rb")} \\\n" \
          "  -I #{Shell.quote("#{out}/ruby")} #{flags} \\\n" \
          "  --cc=#{prefix}/bin/cc \\\n  #{words} \\\n  -o #{Shell.quote("#{out}/#{name}")}\n"
      end

      # ---- what the binary knows -----------------------------------------

      # The file that takes the place of the framework's
      # (cybertrain/static_parts.rb): its directory is the first -I.
      PARTS = "cybertrain/static_parts.rb"

      # The libraries a static binary carries: the file of licenses/ and
      # the heading `./NAME licenses` prints it under.
      LINKED_LICENSES = [["openssl", "OpenSSL"], ["zlib", "zlib"], ["sqlite", "SQLite"],
                         ["musl", "musl (the C library)"], ["zig", "zig (compiler-rt)"]].freeze

      # PARTS of a static build: that it is one, whether it can open a
      # library, and the licenses.
      def self.parts_source(prefix, target, desktop = "")
        macos = StaticToolchain.macos?(target)
        notices = +""
        LINKED_LICENSES.each do |part|
          next if macos && part[0] == "musl" # the C library is the machine's

          notices << Licenses.section(part[1], File.read("#{prefix}/licenses/#{part[0]}.txt"))
        end
        "# Written by `cybertrain build --static`.\nmodule Cybertrain\n  module StaticParts\n    LINKED = true\n    OPENS_LIBRARIES = #{macos}\n" \
          "    DESKTOP = #{desktop.inspect}\n    SYSTEM = \"#{macos ? "macos" : "linux"}\"\n\n" \
          "    NOTICES = <<'NOTICES_OF_THE_STATIC_BUILD'\n#{notices}NOTICES_OF_THE_STATIC_BUILD\n  end\nend\n"
      end

      # ---- source paths --------------------------------------------------

      # OLD=NEW for each directory whose files the binary names (in a
      # backtrace, in __dir__): a file of the application by its path below
      # base, one of a package or of Spinel below the package's name. Both
      # compilers take the last OLD that a path starts with, so a directory
      # inside another one comes after it.
      # @param base [String] the application's directory
      # @param dirs [Array<String>] the -I directories, base among them
      # @param prefix [String] the static toolchain's
      # @return [Array<String>]
      def self.prefix_maps(base, dirs, prefix)
        olds = Array.new(0) { "" }
        maps = Array.new(0) { "" }
        add_map(olds, maps, prefix, "cybertrain-static")
        add_map(olds, maps, "#{prefix}/spinel", "spinel")
        dirs.each do |dir|
          add_map(olds, maps, dir, package_name(dir)) unless dir == base || File.realpath(dir) == base
        end
        # base alone is what __dir__ of a file right in it answers.
        add_map(olds, maps, base, ".")
        add_map(olds, maps, "#{base}/", "")
        sorted = Array.new(0) { "" }
        olds.map { |old| old.size }.uniq.sort.each do |size|
          olds.each_with_index { |old, i| sorted << maps[i] if old.size == size }
        end
        sorted
      end

      # Both compilers end OLD at the first "=", so a directory with one in
      # its name would stay in the binary: false, after naming it.
      def self.mappable?(maps)
        odd = maps.find { |map| map.count("=") > 1 }
        return true if odd.nil?

        puts "error: --static keeps this machine's paths out of the binary and cannot do so for a directory " \
             "whose path contains '=': #{odd[0, odd.rindex("=").to_i]}"
        false
      end

      # Under the name given and under the real one (a linked directory):
      # spin prints one, the compiler may write the other.
      def self.add_map(olds, maps, old, new)
        real = File.exist?(old) ? File.realpath(old) : old
        real = "#{real}/" if old.end_with?("/") && !real.end_with?("/")
        [old, real].uniq.each do |path|
          next if olds.include?(path)

          olds << path
          maps << "#{path}=#{new}"
        end
        nil
      end

      # [package] name of the package in dir, else the directory's.
      def self.package_name(dir)
        name = File.file?("#{dir}/spin.toml") ? Build.app_name(dir) : ""
        name == "" ? File.basename(dir) : name
      end

      # The maps for the C compiler: the sh that bin/cc reads.
      def self.c_words(maps)
        words = maps.map { |map| Shell.quote("-ffile-prefix-map=#{map}") }
        "set -- #{words.join(" ")} \"$@\"\n"
      end

      # The paths --file-prefix-map leaves in the C that Spinel writes
      # (docs/spinel-feedback.md BL). The texts of `warn "...", uplevel: 1`
      # ("FILE:LINE: warning: ", an argument of sp_upl_warn_text or an entry
      # of a call's table _uL) get the names of the maps. The load path,
      # the files a require by a computed name can find and the directory a
      # computed require_relative starts from are compared with each other
      # when it runs, as absolute paths, so they move together below a
      # directory that no machine has: /cybertrain-build. Only those are
      # rewritten: a String of the application that holds such a path is the
      # application's (its length and hash are in the C as well). Spinel
      # writes a path as a C string literal, so OLD is spelled as one here
      # too. OLD is replaced once, where the path begins and one of its names
      # ends: built in /app, /app/lib/app/x keeps its second app, and
      # /appliance is another directory.
      REST_OF_PATHS = <<~'PERL'
        # usage: paths.pl MAPS FILE.c (written by `cybertrain build --static`)
        use strict;
        use warnings;
        my ($maps, $file) = @ARGV;
        sub c_text {
          my ($text) = @_;
          $text =~ s/([\\"])/\\$1/g;
          $text =~ s/([^\x20-\x7e])/sprintf("\\%03o", ord($1))/ge;
          return $text;
        }
        open(my $list, "<:raw", $maps) or die "$maps: $!";
        my (%new, %place);
        while (my $line = <$list>) {
          chomp $line;
          my ($from, $to) = split(/=/, $line, 2);
          $new{c_text($from)} = c_text($to);
          my $own = $to eq "." || $to eq "";
          $place{c_text($from)} = c_text("/cybertrain-build/" . ($own ? "app" . ($to eq "" ? "/" : "") : "packages/$to"));
        }
        close($list);
        my $old = join("|", map { quotemeta($_) . (m{/$} ? "" : "(?=/|\$)") } sort { length($b) <=> length($a) } keys %new);
        sub mapped {
          my ($text, $names) = @_;
          $text =~ s{^($old)}{$names->{$1}};
          return $text;
        }
        # The same in each literal of a list.
        sub each_mapped {
          my ($list, $names) = @_;
          $list =~ s/(\(&\("\\xff" ")((?:[^"\\]|\\.)*)(?="\)\[1\]\))/$1 . mapped($2, $names)/ge;
          return $list;
        }
        open(my $in, "<:raw", $file) or die "$file: $!";
        open(my $out, ">:raw", "$file.new") or die "$file.new: $!";
        my $text = qr/(?:[^"\\]|\\.)*/;
        while (my $line = <$in>) {
          if (index($line, "sp_upl_warn_text(") >= 0) {
            $line =~ s/(sp_upl_warn_text\(\(&\("\\xff" ")($text)(?=:[0-9]+: warning: "\)\[1\]\), )/$1 . mapped($2, \%new)/ge;
          }
          if (index($line, "static const char *const _uL") >= 0) {
            $line =~ s/(static const char \*const _uL[0-9]+\[\] = \{)(.*?)( \};)/$1 . each_mapped($2, \%new) . $3/ge;
          }
          if (index($line, "sp_LoadCand") >= 0) {
            $line =~ s/(\{\(&\("\\xff" ")($text)(?="\)\[1\]\), [^{}]*&sp_loaded_)/$1 . mapped($2, \%place)/ge;
          }
          if (index($line, "sp_Kernel_require_relative") >= 0) {
            $line =~ s/(\(&\("\\xff" ")($text)(?="\)\[1\]\), 1, [01], sp_Kernel_require_relative)/$1 . mapped($2, \%place)/ge;
          }
          if (index($line, " _lp[] = {") >= 0) {
            $line =~ s/( _lp\[\] = \{)(.*?)(\};)/$1 . each_mapped($2, \%place) . $3/ge;
          }
          print $out $line or die "$file.new: $!";
        }
        close($out) or die "$file.new: $!";
        rename("$file.new", $file) or die "$file: $!";
      PERL

      # What spinel runs between writing the C ($2) and compiling it. It
      # asks whether to skip the compile, and 1 says no. A C file that could
      # not be rewritten is removed, which fails the build.
      def self.rest_script(out)
        "perl #{Shell.quote("#{out}/paths.pl")} #{Shell.quote("#{out}/paths.txt")} \"$2\" || rm -f \"$2\"\nexit 1\n"
      end
    end
  end
end
