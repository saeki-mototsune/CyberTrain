module Cybertrain
  # The parameter names whose values never reach a log line or the
  # development error page: Rails' `filter_parameters`. A name is filtered
  # when it contains one of {ParameterFilter.names}, ASCII letters compared
  # case-insensitively, so `password` also filters `user[password]` and
  # `password_confirmation`, and `token` filters `authenticity_token`.
  # A name written `^code$` filters only the parameter named `code`, and
  # not `postal_code`: `^` and `$` hold the match to the start and the end
  # of the name, as in Rails' Regexps, and either may stand alone.
  #
  # The list starts as {DEFAULT_NAMES}; Application#boot installs
  # Config#filter_parameters (`CYBERTRAIN_FILTER_PARAMETERS`) here, since
  # the HTTP layer cannot read the Config itself (the Params.max_page
  # shape). RequestLogger filters the query string of its `Started` line
  # with {ParameterFilter.filter_query} and its path with
  # {ParameterFilter.filter_path} (signed tokens, and the segment after
  # each of {ParameterFilter.path_prefixes}); Dev::ErrorPage the
  # request line and its parameter dump; HostAuthorization the path of its
  # `Blocked host` line.
  #
  # Every scan here works on bytes: a query string or a parameter name may
  # hold any bytes, invalid UTF-8 included, and is read through a `to_s`
  # local (spikes/NOTES.md rules 52 and 62).
  # @example config/app.rb
  #   config.filter_parameters = config.filter_parameters + ["otp", "ssn"]
  # @api public
  module ParameterFilter
    # What a filtered value is replaced with.
    # @api public
    FILTERED = "[FILTERED]"

    # The names filtered by default (and Config#filter_parameters' default).
    # @api public
    DEFAULT_NAMES = ["password", "password_confirmation", "token", "secret", "secret_key_base",
                     "session_key", "api_key", "authorization", "^code$"]

    # The installed names, lowercase, without empty ones: a module-level
    # ivar (spikes/NOTES.md rule 18), a copy so that the constant stays
    # what it says.
    @filter_names = DEFAULT_NAMES.dup

    # @return [Array<String>] the names filtered now, lowercase
    # @api public
    def self.names
      @filter_names
    end

    # Installs the names to filter (Application#boot passes
    # Config#filter_parameters). Each is lowercased; empty ones are
    # dropped, so `[]` turns filtering off.
    # @param list [Array<String>]
    # @return [nil]
    # @api public
    def self.names=(list)
      names = Array.new(0) { "" }
      i = 0
      while i < list.size
        name = list[i].to_s.downcase
        names << name unless name.empty?
        i += 1
      end
      @filter_names = names
      nil
    end

    # The installed path prefixes (Config#filter_path_prefixes): a
    # module-level ivar with a typed seed (spikes/NOTES.md rules 9 and 18).
    @path_prefixes = Array.new(0) { "" }

    # @return [Array<String>] the path prefixes whose next segment
    #   {ParameterFilter.filter_path} masks
    # @api public
    def self.path_prefixes
      @path_prefixes
    end

    # Installs the path prefixes (Application#boot passes
    # Config#filter_path_prefixes, which validation_error has checked: each
    # starts and ends with "/"). Empty ones are dropped, so `[]` masks no
    # path by its place.
    # @param list [Array<String>]
    # @return [nil]
    # @api public
    def self.path_prefixes=(list)
      prefixes = Array.new(0) { "" }
      i = 0
      while i < list.size
        prefix = list[i].to_s
        prefixes << prefix unless prefix.empty?
        i += 1
      end
      @path_prefixes = prefixes
      nil
    end

    # Whether a parameter's value is filtered: its name contains one of
    # {ParameterFilter.names} (`^` and `$` as above), ASCII case-insensitively.
    # @example
    #   Cybertrain::ParameterFilter.filter?("user[Password]")  # => true
    # @param name [String] the parameter name as the application sees it
    #   (decoded)
    # @return [Boolean]
    # @api public
    def self.filter?(name)
      s = name.to_s # NOTES rule 62
      bytes = Array.new(0) { 0 }
      i = 0
      n = s.bytesize
      while i < n
        bytes << ParameterFilter.lower_byte(s.getbyte(i))
        i += 1
      end
      ParameterFilter.bytes_match?(bytes)
    end

    # A query string (or urlencoded form body) with the value of each
    # filtered pair replaced by `[FILTERED]`: `user%5Bpassword%5D=x&page=2`
    # becomes `user%5Bpassword%5D=[FILTERED]&page=2`. Pairs are split on
    # `&`; each name is percent-decoded (`+` as a space) for the
    # comparison only, and everything else is copied byte for byte,
    # undecoded, so the result is still the text as sent apart from the
    # filtered values. A pair without `=` has no value and is kept.
    # @param text [String]
    # @return [String]
    # @api public
    def self.filter_query(text)
      s = text.to_s # NOTES rule 62
      n = s.bytesize
      return s if n == 0 || @filter_names.empty?

      # Started as +"" and filled with << only (NOTES rules 60 and 66).
      out = +""
      i = 0
      while i <= n
        j = i
        j += 1 while j < n && s.getbyte(j) != 38
        e = i
        e += 1 while e < j && s.getbyte(e) != 61
        if e < j && ParameterFilter.encoded_name_match?(s, i, e)
          out << s.byteslice(i, e - i + 1).to_s
          out << FILTERED
        else
          out << s.byteslice(i, j - i).to_s
        end
        out << "&" if j < n
        i = j + 1
      end
      out
    end

    # A path as a log line may show it. Two kinds of segment are replaced
    # by `[FILTERED]`; every other byte is kept as sent.
    #
    # One shaped like a {Cybertrain::Token} (1 to 18 digits, `--`, 1 to 18
    # digits, `--`, 64 hex digits; a `.format` after it is kept), wherever
    # it is: `/passwords/7--1900--<64 hex>/edit` becomes
    # `/passwords/[FILTERED]/edit`, so a password reset or confirmation
    # link's token never reaches the log, whatever {.names} holds.
    #
    # And the whole segment that follows one of {.path_prefixes}, whatever
    # its shape, when the path starts with that prefix: with `/results/`
    # listed, `/results/Zm9v.YmFy/share` becomes `/results/[FILTERED]/share`.
    # That is for a secret of the application's own in a URL (a share
    # link's token). `/results/` itself, with nothing after the prefix, is
    # kept.
    #
    # Both are recognized as the Router reads the path, percent-decoded:
    # `/passwords/%37--1900--<64 hex>` is routed with the token
    # `7--1900--<64 hex>`, and `/result%73/x` as `/results/x`, so they are
    # masked too.
    #
    # Log lines written before routing (no parameter names yet:
    # RequestLogger's `Started`, HostAuthorization's `Blocked host`) use
    # it, and so do the request scope of an error report and the
    # development error page.
    # @param path [String]
    # @return [String]
    # @api public
    def self.filter_path(path)
      s = path.to_s # NOTES rule 62
      n = s.bytesize
      secret_at = ParameterFilter.prefixed_segment_start(s)
      out = +""
      i = 0
      while i < n
        if s.getbyte(i) == 47
          out << "/"
          i += 1
          next
        end
        j = i
        j += 1 while j < n && s.getbyte(j) != 47
        stop = ParameterFilter.token_end(s, i, j)
        if i == secret_at
          out << FILTERED
        elsif stop >= 0
          out << FILTERED
          out << s.byteslice(stop, j - stop).to_s
        else
          out << s.byteslice(i, j - i).to_s
        end
        i = j
      end
      out
    end

    # The byte at which the segment after a listed prefix starts, for the
    # first of {.path_prefixes} that s starts with; -1 when s starts with
    # none. s is read percent-decoded as the Router reads it, so
    # `/result%73/x` starts with `/results/`; a "/" of the prefix must be a
    # raw "/" (an escaped one does not split segments). Compared byte by
    # byte: a path may hold invalid UTF-8 (NOTES rule 52).
    def self.prefixed_segment_start(s)
      n = s.bytesize
      p = 0
      while p < @path_prefixes.size
        prefix = @path_prefixes[p]
        m = prefix.bytesize
        i = 0
        k = 0
        while k < m && i < n
          want = prefix.getbyte(k)
          if want == 47
            break unless s.getbyte(i) == 47

            i += 1
          else
            break unless ParameterFilter.decoded_at(s, i, n) == want

            i += ParameterFilter.escape_width(s, i, n)
          end
          k += 1
        end
        return i if k == m

        p += 1
      end
      -1
    end

    # Where a token shape that starts at byte `from` of s ends (before
    # `limit`), or -1 when there is none. Read as the Router reads the
    # segment, percent-decoded (a `%XX` escape is one byte, a malformed one
    # stays literal), so `%37--1900--...` is the token `7--1900--...`; the
    # end is a raw byte index. Decoded byte by byte with no String built:
    # a segment without an escape costs what it did before.
    def self.token_end(s, from, limit)
      i = from
      part = 0
      while part < 2
        count = 0
        while i < limit && ParameterFilter.digit?(ParameterFilter.decoded_at(s, i, limit))
          count += 1
          i += ParameterFilter.escape_width(s, i, limit)
        end
        return -1 if count == 0 || count > 18

        dash = 0
        while dash < 2
          return -1 unless i < limit && ParameterFilter.decoded_at(s, i, limit) == 45

          i += ParameterFilter.escape_width(s, i, limit)
          dash += 1
        end
        part += 1
      end
      count = 0
      while i < limit && ParameterFilter.hex_value(ParameterFilter.decoded_at(s, i, limit)) >= 0
        count += 1
        i += ParameterFilter.escape_width(s, i, limit)
      end
      return -1 unless count == 64
      return i if i == limit

      ParameterFilter.decoded_at(s, i, limit) == 46 ? i : -1
    end

    # The byte the Router reads at byte i of s (before `limit`): a valid
    # `%XX` escape's value, else the byte itself.
    def self.decoded_at(s, i, limit)
      b = s.getbyte(i)
      return b unless ParameterFilter.escape_width(s, i, limit) == 3

      ParameterFilter.hex_value(s.getbyte(i + 1)) * 16 + ParameterFilter.hex_value(s.getbyte(i + 2))
    end

    # 3 for a valid `%XX` escape at byte i of s (before `limit`), else 1.
    def self.escape_width(s, i, limit)
      return 1 unless s.getbyte(i) == 37 && i + 2 < limit
      unless ParameterFilter.hex_value(s.getbyte(i + 1)) >= 0 && ParameterFilter.hex_value(s.getbyte(i + 2)) >= 0
        return 1
      end

      3
    end

    def self.digit?(b)
      b >= 48 && b <= 57
    end

    # Whether the percent-encoded name in bytes [from, stop) of s, decoded,
    # contains a filtered name. A malformed escape stays literal.
    def self.encoded_name_match?(s, from, stop)
      bytes = Array.new(0) { 0 }
      i = from
      while i < stop
        b = s.getbyte(i)
        if b == 43
          bytes << 32
          i += 1
        elsif b == 37 && i + 2 < stop && ParameterFilter.hex_value(s.getbyte(i + 1)) >= 0 &&
              ParameterFilter.hex_value(s.getbyte(i + 2)) >= 0
          bytes << ParameterFilter.lower_byte(ParameterFilter.hex_value(s.getbyte(i + 1)) * 16 +
                                              ParameterFilter.hex_value(s.getbyte(i + 2)))
          i += 3
        else
          bytes << ParameterFilter.lower_byte(b)
          i += 1
        end
      end
      ParameterFilter.bytes_match?(bytes)
    end

    # Whether the lowercased name bytes contain one of the filtered names,
    # at the start or the end when the name says so (`^`, `$`).
    def self.bytes_match?(bytes)
      names = @filter_names
      k = 0
      while k < names.size
        return true if ParameterFilter.contains?(bytes, names[k])

        k += 1
      end
      false
    end

    # Whether `needle` (lowercase, with an optional leading `^` and trailing
    # `$`) occurs in `bytes`.
    def self.contains?(bytes, needle)
      w = needle.to_s # NOTES rule 62
      from = w.getbyte(0) == 94 ? 1 : 0
      stop = w.bytesize
      stop -= 1 if stop > from && w.getbyte(stop - 1) == 36
      m = stop - from
      return false if m == 0 || m > bytes.size

      last = bytes.size - m
      start = stop < w.bytesize ? last : 0
      last = 0 if from == 1
      while start <= last
        j = 0
        j += 1 while j < m && bytes[start + j] == w.getbyte(from + j)
        return true if j == m

        start += 1
      end
      false
    end

    def self.lower_byte(b)
      b >= 65 && b <= 90 ? b + 32 : b
    end

    # 0..15 for an ASCII hex digit, -1 otherwise.
    def self.hex_value(b)
      return b - 48 if b >= 48 && b <= 57
      return b - 55 if b >= 65 && b <= 70
      return b - 87 if b >= 97 && b <= 102

      -1
    end
  end
end
