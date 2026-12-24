# The ad hoc signature of a NAME.app, made without Apple's codesign so that a
# Mac's bundle can come from Linux. A Mac with Apple silicon runs no unsigned
# code, so the linker signs the program; but that signature says nothing of
# the bundle around it, and macOS calls a downloaded bundle like that
# "damaged", which its user cannot overrule. Signed as a bundle it is one of
# an unknown developer, which they can allow.
#
# It names no one: a Developer ID signature needs its owner's certificate and
# codesign (docs/design.md D234). The formats are those of Apple's
# cs_blobs.h and mach-o/loader.h.
# Plain Ruby: runs under CRuby (the gem) and compiles under Spinel.
require "digest"

module Cybertrain
  module CLI
    module MacSignature
      # Mach-O load commands (little-endian).
      SEGMENT = 0x19
      SIGNATURE = 0x1d
      # Code signing blobs (big-endian).
      SUPERBLOB = 0xfade0cc0
      DIRECTORY = 0xfade0c02
      REQUIREMENTS = 0xfade0c01
      CMS = 0xfade0b01

      # Apple silicon's pages, as in the linker's signature.
      PAGE = 16_384
      HASH = 32
      DIRECTORY_HEADER = 88
      # Info.plist, the requirements and CodeResources.
      SPECIAL = 3

      # _CodeSignature/CodeResources of a bundle that holds nothing but its
      # program and Info.plist: no file to list, and codesign's own rules.
      RESOURCES = <<'XML'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>files</key>
	<dict/>
	<key>files2</key>
	<dict/>
	<key>rules</key>
	<dict>
		<key>^Resources/</key>
		<true/>
		<key>^version.plist$</key>
		<true/>
	</dict>
	<key>rules2</key>
	<dict>
		<key>^.*</key>
		<true/>
		<key>^Info\.plist$</key>
		<dict>
			<key>omit</key>
			<true/>
			<key>weight</key>
			<real>20</real>
		</dict>
		<key>^PkgInfo$</key>
		<dict>
			<key>omit</key>
			<true/>
			<key>weight</key>
			<real>20</real>
		</dict>
	</dict>
</dict>
</plist>
XML

      # The program with the bundle's signature in place of the linker's.
      # program itself when it has none: one for Intel, where a program may
      # be unsigned.
      # @param program [String] the bytes of a 64-bit Mach-O file
      # @param identifier [String] CFBundleIdentifier
      # @param plist [String] Info.plist
      # @return [String]
      def self.sign(program, identifier, plist)
        command = find(program, SIGNATURE, "")
        linkedit = find(program, SEGMENT, "__LINKEDIT")
        text = find(program, SEGMENT, "__TEXT")
        return program if command == 0 || linkedit == 0 || text == 0

        limit = little(program, command + 8, 4)
        pages = (limit + PAGE - 1) / PAGE
        hashes = DIRECTORY_HEADER + identifier.bytesize + 1 + (SPECIAL * HASH)
        directory_size = hashes + (pages * HASH)
        # Superblob and its index of three, directory, requirements, CMS.
        size = 12 + 24 + directory_size + 12 + 8
        padded = (size + 15) / 16 * 16

        # The load commands are in the first page that is hashed, so they
        # change first.
        start = little(program, linkedit + 40, 8)
        length = limit + padded - start
        head = program.byteslice(0, limit).to_s.b
        head = put_bytes(head, command + 12, little_bytes(padded, 4))
        head = put_bytes(head, linkedit + 32, little_bytes((length + 0x3fff) / 0x4000 * 0x4000, 8))
        head = put_bytes(head, linkedit + 48, little_bytes(length, 8))

        requirements = big(REQUIREMENTS) + big(12) + big(0)
        directory = big(DIRECTORY) + big(directory_size) + big(0x20400) + big(2) + big(hashes) +
                    big(DIRECTORY_HEADER) + big(SPECIAL) + big(pages) + big(limit) +
                    # Hash size, SHA-256, no platform, pages of 2^14.
                    big(0x2002000e) + big(0) + big(0) + big(0) + big(0) + big(0) + big(0) +
                    # The executable segment, and that this is a main program.
                    big(0) + big(little(program, text + 40, 8)) + big(0) + big(little(program, text + 48, 8)) +
                    big(0) + big(1)
        directory = directory + identifier.b + "\0".b
        [RESOURCES, requirements, plist].each { |part| directory << Digest::SHA256.digest(part) }
        page = 0
        while page < pages
          directory << Digest::SHA256.digest(head.byteslice(page * PAGE, PAGE).to_s)
          page += 1
        end

        blob = big(SUPERBLOB) + big(size) + big(3) + big(0) + big(36) + big(2) + big(36 + directory_size) +
               big(0x10000) + big(48 + directory_size)
        blob << directory << requirements << big(CMS) << big(8)
        head << blob << ("\0".b * (padded - size))
        head
      end

      # Where the load command is, 0 without one; a segment also by its name.
      def self.find(program, kind, name)
        at = 32
        left = little(program, 16, 4)
        while left > 0
          same = little(program, at, 4) == kind
          same = false if same && name != "" && program.byteslice(at + 8, 16).to_s.b.delete("\0") != name
          return at if same

          at += little(program, at + 4, 4)
          left -= 1
        end
        0
      end

      def self.little(bytes, at, size)
        value = 0
        i = size - 1
        while i >= 0
          value = value * 256 + bytes.getbyte(at + i).to_i
          i -= 1
        end
        value
      end

      def self.little_bytes(value, size)
        text = [value % 0x100000000].pack("V")
        text += [value / 0x100000000].pack("V") if size == 8
        text
      end

      def self.big(value)
        [value].pack("N")
      end

      def self.put_bytes(bytes, at, part)
        rest = at + part.bytesize
        bytes.byteslice(0, at).to_s + part + bytes.byteslice(rest, bytes.bytesize - rest).to_s
      end
    end
  end
end
