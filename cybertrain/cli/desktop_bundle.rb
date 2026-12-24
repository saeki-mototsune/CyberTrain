# What `cybertrain build --desktop` leaves in dist/: the program with the
# desktop's behaviour (Cybertrain::Desktop) as one file to hand out. For
# Linux that is the binary. For macOS it is an archive with NAME.app: a
# bare program opened in the Finder starts in a Terminal window, one in an
# .app does not, and an .app is a directory, so it travels in an archive.
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "cybertrain/cli/mac_signature"
require "cybertrain/cli/static_toolchain"
require "cybertrain/cli/templates"
require "cybertrain/generator/dialect"
require "cybertrain/shell"

module Cybertrain
  module CLI
    module DesktopBundle
      # Why the application in root cannot be a desktop build, or "".
      def self.problem(root, name)
        path = "#{root}/bin/#{name}.rb"
        source = File.file?(path) ? File.read(path) : ""
        return "" unless Gen::Dialect.in_source(source) == "mysql"

        "a desktop build keeps its data in SQLite, and bin/#{name}.rb requires the MySQL adapter"
      end

      # Puts the binary built for target into dist/, under file's name
      # ("blog-desktop-linux-arm64"), and answers the path below root of what
      # to hand out. Each is made beside its place and renamed into it, so a
      # copy that runs keeps its file.
      def self.assemble(root, name, binary, target, file)
        dist = "#{root}/dist"
        Templates.mkdir_p(dist)
        work = "#{dist}/.#{file}.tmp"
        Build.rm_tree(work)
        Dir.mkdir(work)
        unless StaticToolchain.macos?(target)
          copy(binary, "#{work}/#{file}")
          File.rename("#{work}/#{file}", "#{dist}/#{file}")
          Build.rm_tree(work)
          return "dist/#{file}"
        end

        contents = "#{work}/#{name}.app/Contents"
        Templates.mkdir_p("#{contents}/MacOS")
        Templates.mkdir_p("#{contents}/_CodeSignature")
        plist = info_plist(name, version(root))
        File.write("#{contents}/Info.plist", plist)
        File.write("#{contents}/_CodeSignature/CodeResources", MacSignature::RESOURCES)
        program = "#{contents}/MacOS/#{name}"
        File.binwrite(program, MacSignature.sign(File.binread(binary), "local.#{identifier(name)}", plist))
        File.chmod(0o755, program)
        archive = "#{file}.tar.gz"
        raise InvalidArgument, "could not write dist/#{archive}" unless system(archive_command(work, name, file))

        File.rename("#{work}/#{archive}", "#{dist}/#{archive}")
        Build.rm_tree(work)
        "dist/#{archive}"
      end

      # NAME.app of the directory work as FILE.tar.gz there: without metadata
      # of this Mac's files (AppleDouble "._" entries), and without the name
      # of who builds. GNU's tar and macOS's have other options for that.
      def self.archive_command(work, name, file)
        "cd #{Shell.quote(work)} && " \
          "case \"$(tar --version)\" in " \
          "*GNU*) set -- --owner=0 --group=0 --numeric-owner ;; " \
          "*) set -- --uid 0 --gid 0 --uname '' --gname '' ;; esac && " \
          "COPYFILE_DISABLE=1 tar -c \"$@\" -f #{Shell.quote("#{file}.tar")} #{Shell.quote("#{name}.app")} && " \
          "gzip -9 #{Shell.quote("#{file}.tar")}"
      end

      def self.copy(from, to)
        raise InvalidArgument, "could not copy #{from} to dist/" unless system("cp #{Shell.quote(from)} #{Shell.quote(to)}")

        File.chmod(0o755, to)
        nil
      end

      # What the build prints last.
      def self.lines(path, name, target)
        label = StaticToolchain.target_label(target)
        unless StaticToolchain.macos?(target)
          return "#{path}       (the one file to hand out, for #{label})\n" \
                 "run:  #{path}   (its data: ~/.local/share/#{name})\n"
        end

        "#{path}       (the one file to hand out, for #{label}: #{name}.app is in it)\n" \
          "run:  open it, then #{name}.app   (its data: ~/Library/Application Support/#{name})\n" \
          "note: #{name}.app is not signed with an Apple Developer ID, so a Mac that downloads it asks its user " \
          "to allow it (System Settings, Privacy & Security)\n"
      end

      # [package] version of spin.toml, "0" without one.
      def self.version(root)
        in_package = false
        File.read("#{root}/spin.toml").each_line do |line|
          text = line.strip
          in_package = text.start_with?("[package]") if text.start_with?("[")
          next unless in_package

          match = text.match(/\Aversion\s*=\s*["']([0-9A-Za-z.+-]+)["']/)
          return match[1].to_s unless match.nil?
        end
        "0"
      end

      # LSUIElement: no icon in the Dock, where a program without a window
      # would stay "not responding". LSEnvironment is what tells the program
      # that it was opened as an .app (Cybertrain::Desktop::BUNDLE_ENV).
      def self.info_plist(name, version)
        entries = [["CFBundleExecutable", name], ["CFBundleIdentifier", "local.#{identifier(name)}"],
                   ["CFBundleName", name], ["CFBundlePackageType", "APPL"],
                   ["CFBundleInfoDictionaryVersion", "6.0"], ["CFBundleShortVersionString", version],
                   ["CFBundleVersion", version], ["LSMinimumSystemVersion", StaticToolchain::MACOS_VERSION]]
        text = +"<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" \
                "<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n" \
                "<plist version=\"1.0\">\n<dict>\n"
        entries.each { |entry| text << "  <key>#{entry[0]}</key>\n  <string>#{escape(entry[1])}</string>\n" }
        text << "  <key>LSUIElement</key>\n  <true/>\n"
        text << "  <key>LSEnvironment</key>\n  <dict>\n    <key>CYBERTRAIN_DESKTOP_APP</key>\n    <string>1</string>\n  </dict>\n"
        text << "</dict>\n</plist>\n"
        text
      end

      # A bundle identifier has letters, digits, "-" and ".".
      def self.identifier(name)
        name.gsub(/[^A-Za-z0-9.-]/, "-")
      end

      def self.escape(text)
        text.gsub("&", "&amp;").gsub("<", "&lt;").gsub(">", "&gt;")
      end
    end
  end
end
