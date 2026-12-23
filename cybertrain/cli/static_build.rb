# The compile step of `cybertrain build --static`: the application, by the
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

        "--static cannot link allocator = \"#{allocator}\" (spin.toml): a static binary holds no such library; " \
          "comment the line out to build with --static"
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
      def self.compile(root, name, target, runner)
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
          flags = spin_words(base, environment(prefix, out), prefix)
          return false if flags == ""

          File.write("#{out}/build.sh", script(base, name, target, flags, maps))
          runner.run_step(root, "sh #{dir(target)}/build.sh") && File.file?(binary)
        ensure
          # What zig keeps of each compile: hundreds of megabytes that the
          # next build, whose C differs, does not use.
          system("rm -rf #{Shell.quote("#{out}/cache")}")
        end
      end

      # `spin flags` of the target's Spinel, which first compiles the C the
      # packages carry; "" when it fails (it said why).
      def self.spin_words(base, env, prefix)
        `cd #{Shell.quote(base)} && #{env} #{prefix}/spinel/spin flags`.strip
      end

      # The step as a script, which can be read and run again.
      def self.script(base, name, target, flags, maps)
        prefix = StaticToolchain.prefix(target)
        out = "#{base}/#{dir(target)}"
        words = maps.map { |map| "--file-prefix-map #{Shell.quote(map)}" }.join(" \\\n  ")
        "# Written by `cybertrain build --static`: compiles bin/#{name}.rb for #{target}.\n" \
          "export #{environment(prefix, out)} SPINEL_SKIP_BUILD_IF=#{Shell.quote("#{out}/paths.sh")}\n" \
          "exec #{prefix}/spinel/spinel #{Shell.quote("#{base}/bin/#{name}.rb")} \\\n  #{flags} \\\n" \
          "  --cc=#{prefix}/bin/cc \\\n  #{words} \\\n  -o #{Shell.quote("#{out}/#{name}")}\n"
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

      # The paths --file-prefix-map leaves in the C that Spinel writes: the
      # texts of `warn "...", uplevel: 1` ("FILE:LINE: warning: "), the
      # load path, and the table a require by a computed name is looked up
      # in. Only those are rewritten: a String of the application that holds
      # such a path is the application's. Spinel writes a path as a C string
      # literal, so OLD is spelled as one here too.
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
        my %new;
        while (my $line = <$list>) {
          chomp $line;
          my ($from, $to) = split(/=/, $line, 2);
          $new{c_text($from)} = c_text($to);
        }
        close($list);
        my $old = join("|", map { quotemeta } sort { length($b) <=> length($a) } keys %new);
        sub mapped {
          my ($text) = @_;
          $text =~ s/($old)/$new{$1}/g;
          return $text;
        }
        open(my $in, "<:raw", $file) or die "$file: $!";
        open(my $out, ">:raw", "$file.new") or die "$file.new: $!";
        while (my $line = <$in>) {
          if ($line =~ /^static const sp_LoadCand sp_load_candidates\[/) {
            $line = mapped($line);
          } elsif (index($line, ": warning: ") >= 0) {
            $line =~ s/"((?:[^"\\]|\\.)*:[0-9]+: warning: )"/"\"" . mapped($1) . "\""/ge;
          }
          if (index($line, " _lp[] = {") >= 0) {
            $line =~ s/( _lp\[\] = \{)(.*?)(\};)/$1 . mapped($2) . $3/ge;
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
