# String#truncate_bytes (docs/design.md D257). No requires: the mailer, which
# must load without the core, takes its boundary scan from here too.
module Cybertrain
  # Byte offsets in UTF-8 text.
  module Utf8
    # The last character boundary at or before byte `limit` of `text`: `limit`
    # itself unless the character starting before it runs past it. Only a lead
    # byte that claims the byte at `limit` moves the cut, and it is looked for
    # no further than 3 bytes back, so bytes that are not valid UTF-8 stay as
    # they are.
    def self.utf8_boundary(text, limit)
      # A local of one type: openssl's Ruby `getbyte` would break the scan of
      # a boxed String (spikes/NOTES.md rule 62).
      s = text.to_s
      return s.bytesize if limit >= s.bytesize

      start = limit
      while start > 0 && limit - start < 3 && (s.getbyte(start) & 0xC0) == 0x80
        start -= 1
      end
      lead = s.getbyte(start)
      width = 1
      if lead >= 0xF0
        width = 4
      elsif lead >= 0xE0
        width = 3
      elsif lead >= 0xC0
        width = 2
      end
      start + width > limit ? start : limit
    end
  end
end

class String
  # At most `limit` bytes of the String, `omission` included, never ending in
  # half a UTF-8 character; for a column size, an index key or a cap on what
  # one request may store. A String that fits is returned as it is (the same
  # object). `truncate_bytes(7)` of "料金表" is "料金".
  #
  # Unlike ActiveSupport's: the default omission is none (Rails appends "…"),
  # and a "character" is a code point, so an emoji sequence or a letter with a
  # combining mark can be cut between its code points (Rails cuts between
  # grapheme clusters). Bytes that were invalid before the cut are left as
  # they are.
  #
  # @param limit [Integer] the most bytes the result may have
  # @param omission [String, nil] appended to a cut String, within `limit`
  # @return [String]
  # @raise [ArgumentError] when `limit` is negative, or `omission` alone is
  #   longer than it and the String has to be cut
  # @api public
  def truncate_bytes(limit, omission: "")
    raise ArgumentError, "negative truncation length #{limit}" if limit < 0
    return self if bytesize <= limit

    mark = omission.to_s
    if mark.bytesize > limit
      raise ArgumentError, "omission is #{mark.bytesize} bytes, longer than the truncation length of #{limit}"
    end
    byteslice(0, Cybertrain::Utf8.utf8_boundary(self, limit - mark.bytesize)) + mark
  end
end
