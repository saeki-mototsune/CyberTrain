# `cybertrain importmap pin NAME[@VERSION] [--download]`: pins an npm
# package in config/importmap.rb (docs/design.md D134), as importmap-rails'
# `bin/importmap pin` does.
#
# The package comes from jsDelivr. The version is resolved first (the
# package.json of NAME@VERSION, or NAME@latest when none is given), so a pin
# always names one exact release. Without --download the pin is the URL of
# jsDelivr's ES module build of that release:
#
#   pin "@hotwired/turbo", to: "https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.12/+esm"
#
# With --download that file is saved as vendor/javascript/NAME.js and the
# pin names it, so the application serves it and no CDN is involved:
#
#   pin "@hotwired/turbo" # @8.0.12
#
# Either way a pin of the same name is replaced in place; otherwise the line
# is appended. A downloaded module that imports another package (jsDelivr
# writes those imports as "/npm/...") is refused: it would not load from
# vendor/javascript, and fetching its dependencies too is not done yet.
#
# The framework carries no copy of any package (Saeki, 2026-12-11): a file
# under vendor/javascript is the application's, as in Rails.
require "cybertrain/shell"
require "cybertrain/crypto"
require "cybertrain/cli/templates"

module Cybertrain
  module CLI
    module Importmap
      USAGE = "usage: cybertrain importmap pin NAME[@VERSION] [--download]"
      PATH = "config/importmap.rb"
      VENDOR = "vendor/javascript"
      DEFAULT_CDN = "https://cdn.jsdelivr.net/npm"

      # The CDN root, read from CYBERTRAIN_IMPORTMAP_CDN when it is set (the
      # tests point it at a file:// tree).
      def self.cdn
        root = ENV["CYBERTRAIN_IMPORTMAP_CDN"].to_s
        root.empty? ? DEFAULT_CDN : root.delete_suffix("/")
      end

      # args: what follows `importmap`. Returns the exit code.
      def self.run(root, args)
        raise InvalidArgument, USAGE if args.empty? || args[0] != "pin"

        download = false
        specs = Array.new(0) { "" }
        args[1, args.size - 1].each do |a|
          if a == "--download"
            download = true
          elsif a.start_with?("-")
            raise InvalidArgument, "unknown option #{a} (#{USAGE})"
          else
            specs << a
          end
        end
        raise InvalidArgument, USAGE unless specs.size == 1

        path = File.join(root, PATH)
        raise InvalidArgument, "#{PATH} not found: run this inside a cybertrain app" unless File.exist?(path)

        name, wanted = split_spec(specs[0])
        version = resolve(root, name, wanted)
        line = if download
                 vendor(root, name, version)
                 "pin #{name.inspect} # @#{version}"
               else
                 "pin #{name.inspect}, to: #{module_url(name, version).inspect}"
               end
        write_in_place(root, path, with_pin(File.read(path), name, line))
        puts "pin #{name} #{version}#{download ? " (#{VENDOR}/#{name}.js)" : ""}"
        0
      end

      # "@hotwired/turbo@8.0.12" -> ["@hotwired/turbo", "8.0.12"];
      # "lodash" -> ["lodash", "latest"]. The name must be an npm package
      # name and the version a plain release or tag, since both end up in a
      # URL and a file name.
      def self.split_spec(spec)
        at = spec.index("@", 1)
        name = at.nil? ? spec : spec[0, at].to_s
        version = at.nil? ? "latest" : spec[at + 1, spec.size - at - 1].to_s
        raise InvalidArgument, "bad package name '#{name}'" unless package_name?(name)
        raise InvalidArgument, "bad version '#{version}'" unless version_text?(version)

        [name, version]
      end

      # npm's rule for new packages: lower case, an optional @scope/, no
      # leading dot or underscore.
      def self.package_name?(name)
        parts = name.split("/", -1)
        if name.start_with?("@")
          return false unless parts.size == 2

          return name_part?(parts[0][1, parts[0].size - 1].to_s) && name_part?(parts[1])
        end
        parts.size == 1 && name_part?(parts[0])
      end

      def self.name_part?(part)
        return false if part.empty? || part.size > 214
        return false if part.start_with?(".") || part.start_with?("_")

        part.each_char do |c|
          return false unless (c >= "a" && c <= "z") || (c >= "0" && c <= "9") || c == "-" || c == "." || c == "_"
        end
        true
      end

      def self.version_text?(version)
        return false if version.empty? || version.size > 64

        version.each_char do |c|
          letter = (c >= "a" && c <= "z") || (c >= "A" && c <= "Z")
          return false unless letter || (c >= "0" && c <= "9") || c == "-" || c == "." || c == "+"
        end
        true
      end

      # The exact release NAME@wanted is, from its package.json.
      def self.resolve(root, name, wanted)
        text = fetch(root, "#{name}@#{wanted}/package.json")
        version = json_string(text, "version")
        unless version_text?(version)
          raise InvalidArgument, "#{name}@#{wanted}: no version in its package.json"
        end

        version
      end

      def self.module_path(name, version)
        "#{name}@#{version}/+esm"
      end

      def self.module_url(name, version)
        "#{cdn}/#{module_path(name, version)}"
      end

      def self.vendor(root, name, version)
        body = fetch(root, module_path(name, version))
        if body.include?("\"/npm/") || body.include?("'/npm/")
          raise InvalidArgument, "#{name}@#{version} imports other packages; pin it without --download"
        end

        target = File.join(root, VENDOR, "#{name}.js")
        Templates.mkdir_p(File.dirname(target))
        write_in_place(root, target, body)
        nil
      end

      # Writes text to path by way of a sibling file renamed over it, so an
      # interrupted run leaves the old file whole. A path that is a link, or
      # under a directory of the application that is one, is refused: the
      # command writes inside the application only (gen does not follow
      # links in vendor/javascript either, D63).
      def self.write_in_place(root, path, text)
        rel = path[root.size + 1, path.size - root.size - 1].to_s
        walked = root
        rel.split("/").each do |part|
          walked = File.join(walked, part)
          raise InvalidArgument, "#{walked} is a symbolic link; not writing through it" if File.symlink?(walked)
        end
        # An unchanged file keeps its mtime (config/importmap.rb is Ruby the
        # application compiles; a newer one is a reason to build).
        return nil if File.file?(path) && File.read(path) == text

        tmp = "#{path}.#{Cybertrain::Crypto.random_token(6)}.tmp"
        File.write(tmp, text)
        File.rename(tmp, path)
        nil
      end

      # The body at path below the CDN root, through curl (which
      # `cybertrain doctor` checks for), by way of files of this run's own
      # under the application's tmp/. A redirect may only go to https; the
      # connection gets 15 s, the transfer 120 s and 16 MiB. A failure names
      # path and curl's exit status (22: the CDN has no such file, 6 and 7:
      # no connection, 28: timed out, 63: too large).
      CURL = "curl -fsSL --proto-redir =https --connect-timeout 15 --max-time 120 --max-filesize 16777216"

      def self.fetch(root, path)
        dir = File.join(root, "tmp")
        Templates.mkdir_p(dir)
        run = Cybertrain::Crypto.random_token(6)
        body = File.join(dir, "importmap-#{run}")
        status = File.join(dir, "importmap-#{run}.status")
        url = "#{cdn}/#{path}"
        system("#{CURL} -o #{Shell.quote(body)} #{Shell.quote(url)} 2> /dev/null; echo $? > #{Shell.quote(status)}")
        code = File.exist?(status) ? File.read(status).strip : "?"
        text = code == "0" && File.exist?(body) ? File.read(body) : ""
        File.delete(body) if File.exist?(body)
        File.delete(status) if File.exist?(status)
        raise InvalidArgument, "could not fetch #{path} from #{cdn_label} (curl exit status #{code})" unless code == "0"

        text
      end

      def self.cdn_label
        cdn == DEFAULT_CDN ? "jsDelivr" : "CYBERTRAIN_IMPORTMAP_CDN"
      end

      # The string value of "key" at the top of a JSON object: package.json
      # puts "version" there, and a version holds no escapes.
      def self.json_string(text, key)
        at = text.index("\"#{key}\"")
        return "" if at.nil?

        colon = text.index(":", at + key.size + 2)
        return "" if colon.nil?

        open = text.index("\"", colon + 1)
        return "" if open.nil? || !text[colon + 1, open - colon - 1].to_s.strip.empty?

        close = text.index("\"", open + 1)
        return "" if close.nil?

        text[open + 1, close - open - 1].to_s
      end

      # text with the first pin of name replaced by line and any later pin
      # of it dropped (gen keeps the last target of a name pinned twice), or
      # line appended.
      def self.with_pin(text, name, line)
        out = +""
        replaced = false
        text.each_line do |raw|
          if pins?(raw.strip, name)
            out << line << "\n" unless replaced
            replaced = true
          else
            out << raw
          end
        end
        return out if replaced

        out << "\n" unless out.empty? || out.end_with?("\n")
        out << line << "\n"
      end

      def self.pins?(stripped, name)
        ["\"", "'"].each do |q|
          head = "pin #{q}#{name}#{q}"
          next unless stripped.start_with?(head)

          after = stripped[head.size, 1].to_s
          return true if after.empty? || after == "," || after == " " || after == "#"
        end
        false
      end
    end
  end
end
