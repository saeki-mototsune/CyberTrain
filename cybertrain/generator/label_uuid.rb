# Gen::LabelUuid -- the UUID Rails gives a fixture label whose table has a
# UUID key (`ActiveRecord::FixtureSet.identify(label, :uuid)`: the version 5
# UUID of the label in the OID namespace, RFC 9562), with its SHA-1 in pure
# Ruby, so that bin/gen links no digest library (as Gen::Crc32 does without
# zlib).
module Cybertrain
  module Gen
    module LabelUuid
      # 6ba7b812-9dad-11d1-80b4-00c04fd430c8, the OID namespace.
      OID_NAMESPACE = [0x6b, 0xa7, 0xb8, 0x12, 0x9d, 0xad, 0x11, 0xd1,
                       0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8].freeze
      MASK = 0xFFFFFFFF

      # The label's UUID, 36 characters.
      def self.of(label)
        bytes = Array.new(0) { 0 }
        OID_NAMESPACE.each { |b| bytes << b }
        text = label.to_s
        i = 0
        while i < text.bytesize
          bytes << text.getbyte(i).to_i
          i += 1
        end
        words = sha1_words(bytes)
        words[1] = (words[1] & 0xFFFF0FFF) | 0x5000
        words[2] = (words[2] & 0x3FFFFFFF) | 0x80000000
        hex = words[0, 4].map { |w| w.to_s(16).rjust(8, "0") }.join
        "#{hex[0, 8]}-#{hex[8, 4]}-#{hex[12, 4]}-#{hex[16, 4]}-#{hex[20, 12]}"
      end

      # The five 32-bit words of the SHA-1 of `bytes`.
      def self.sha1_words(bytes)
        bits = bytes.size * 8
        data = bytes + [0x80]
        data << 0 while data.size % 64 != 56
        shift = 56
        while shift >= 0
          data << ((bits >> shift) & 0xFF)
          shift -= 8
        end
        out = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]
        at = 0
        while at < data.size
          add_block(out, data, at)
          at += 64
        end
        out
      end

      def self.add_block(out, data, at)
        w = Array.new(80) { 0 }
        i = 0
        while i < 80
          if i < 16
            j = at + (i * 4)
            w[i] = (data[j] << 24) | (data[j + 1] << 16) | (data[j + 2] << 8) | data[j + 3]
          else
            w[i] = rotate(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1)
          end
          i += 1
        end
        a = out[0]
        b = out[1]
        c = out[2]
        d = out[3]
        e = out[4]
        i = 0
        while i < 80
          if i < 20
            f = (b & c) | ((b ^ MASK) & d)
            k = 0x5A827999
          elsif i < 40
            f = b ^ c ^ d
            k = 0x6ED9EBA1
          elsif i < 60
            f = (b & c) | (b & d) | (c & d)
            k = 0x8F1BBCDC
          else
            f = b ^ c ^ d
            k = 0xCA62C1D6
          end
          sum = (rotate(a, 5) + f + e + k + w[i]) & MASK
          e = d
          d = c
          c = rotate(b, 30)
          b = a
          a = sum
          i += 1
        end
        out[0] = (out[0] + a) & MASK
        out[1] = (out[1] + b) & MASK
        out[2] = (out[2] + c) & MASK
        out[3] = (out[3] + d) & MASK
        out[4] = (out[4] + e) & MASK
        nil
      end

      def self.rotate(word, by) = ((word << by) | (word >> (32 - by))) & MASK
    end
  end
end
