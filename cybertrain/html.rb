# Cybertrain::Html -- escaping helpers and Cybertrain::SafeString, the marker
# type views use to say "this string is already safe to drop into HTML",
# and the tag builder (Html.tag and friends).
require "json"
require "cybertrain/blank"
require "cybertrain/generator/inflector"
require "cybertrain/key"

module Cybertrain
  # Named here for the class below (cybertrain/validated.rb has the rest).
  class Validated
  end

  # What {Html.out} and a template (Interpreter#to_output) ask of a record:
  # whether its own HTML is its output, as a RichText's is, and that HTML.
  # Declared here and not in cybertrain/model.rb, so that Html.out may name
  # the class in a program that loads no model.
  class Model < Validated
    # @api private
    def html_output__view? = false
    # @api private
    def html_output__view = ""
  end

  # HTML escaping for controllers and models. Templates escape `<%= %>`
  # output themselves; these are for building HTML in Ruby, e.g. for
  # `render html:`.
  # @api public
  module Html
    # Escapes the five characters that matter for HTML text/attribute
    # contexts. Scans bytes (the five are ASCII, so multibyte UTF-8 sequences
    # are never split) and returns the input untouched when nothing needs
    # escaping, since most interpolated values are plain text. Measured 2.7x
    # faster than an each_char loop under Spinel; this runs for every <%= %>.
    #
    # `&`, `<`, `>`, `"` and `'` become entities.
    # @param value [String]
    # @return [String]
    # @api public
    def self.escape(value)
      # The parameter is polymorphic under Spinel (callers hand in Strings of
      # more than one static type), which made every getbyte and comparison
      # below a dynamic call: most of this method's time. value.to_s has one
      # static type (every to_s in the program returns a String; SafeString's
      # included, see SafeString::EMPTY), so the loops compile to plain
      # C, and for a String it is the String itself, not a copy. It is also
      # what comes back when nothing needs escaping, so callers get a typed
      # String rather than the polymorphic parameter. Spinel 2026.09.12
      # narrowed a parameter used only through to_s to one caller's type (it
      # once inferred an Integer here and turned Strings into "0"), so this
      # used to be a `case value when String`; that no longer happens on
      # 2026.10.27.7020 (docs/spinel-feedback.md, item 2).
      str = value.to_s
      n = str.bytesize
      i = 0
      # Most values need nothing: find the first byte that does before
      # allocating a buffer at all.
      while i < n
        b = str.getbyte(i)
        break if b == 38 || b == 60 || b == 62 || b == 34 || b == 39
        i += 1
      end
      return str if i == n

      buf = +""
      dirty = false
      start = 0
      while i < n
        b = str.getbyte(i)
        if b == 38 || b == 60 || b == 62 || b == 34 || b == 39
          buf << str.byteslice(start, i - start) if i > start
          case b
          when 38 then buf << "&amp;"
          when 60 then buf << "&lt;"
          when 62 then buf << "&gt;"
          when 34 then buf << "&quot;"
          else buf << "&#39;"
          end
          start = i + 1
          dirty = true
        end
        i += 1
      end
      return str unless dirty

      buf << str.byteslice(start, n - start) if n > start
      buf
    end

    # Safe HTML as a double-quoted attribute value: only `"` becomes
    # `&quot;`, as Rails' tag_option does, so the entities it already has
    # are not escaped twice and it cannot close the quotes it sits in.
    # Returns the input itself when it has no `"`.
    # @param value [String]
    # @return [String]
    # @api private
    def self.escape_quotes(value)
      str = value.to_s
      n = str.bytesize
      i = 0
      while i < n
        break if str.getbyte(i) == 34
        i += 1
      end
      return str if i == n

      buf = +""
      start = 0
      while i < n
        if str.getbyte(i) == 34
          buf << str.byteslice(start, i - start) if i > start
          buf << "&quot;"
          start = i + 1
        end
        i += 1
      end
      buf << str.byteslice(start, n - start) if n > start
      buf
    end

    # Marks trusted HTML as safe, so it is output as it is.
    # @example
    #   render html: Cybertrain::Html.safe("<p>#{Cybertrain::Html.escape(@article.title)}</p>")
    # @param str [String]
    # @return [SafeString]
    # @api public
    def self.safe(str)
      SafeString.of(str)
    end

    # Renders any value as a template prints it: nil disappears, a
    # SafeString and the sanitized HTML of a rich text pass through, and the
    # text of everything else is escaped: a list, a level or a file of the
    # request holds what the client wrote as much as a String does.
    def self.out(value)
      case value
      when nil then ""
      when SafeString then value.to_s
      when Model then value.html_output__view? ? value.html_output__view : escape(value.to_s)
      when Array, Hash then escape(ValueText.inspected(value))
      else escape(value.to_s)
      end
    end
  end

  # A string that has already been through Html.escape (or was built from
  # only safe pieces) and should not be escaped again when rendered.
  #
  # Templates print it unescaped (`raw(x)` and `x.html_safe` make one);
  # {Controller#render} `html:` sends it as it is, where a plain String is
  # escaped. It is a wrapper, not a String subclass. There is no
  # `String#html_safe` in Ruby code: use {Html.safe} or `SafeString.of`.
  # @api public
  class SafeString
    # @param str [String] trusted HTML
    # @api public
    def initialize(str)
      @str = str
    end

    # SafeString.of(str), safe for a String made in the argument itself
    # (`SafeString.of("<a>#{x}</a>")`). Under Spinel 2026.09.12 the generated
    # `new` allocates the object before it roots its argument, so a garbage
    # collection in that allocation frees a String that only the argument
    # holds (a use-after-free that showed as a rare crash under load). The
    # parameter of an ordinary method is rooted on entry, so going through
    # one is enough; bind the String to a local first if you call `new`.
    # @param str [String] trusted HTML
    # @return [SafeString]
    # @api public
    def self.of(str)
      SafeString.new(str)
    end

    # @return [String] the HTML
    # @api public
    def to_s
      @str
    end

    def to_str
      @str
    end

    def html_safe?
      true
    end

    def ==(other)
      case other
      when SafeString then @str == other.to_s
      when String then @str == other
      else false
      end
    end

    # Concatenating with a plain String escapes it first, so building up a
    # SafeString piece by piece never lets unsafe content slip through.
    # @param other [String, SafeString]
    # @return [SafeString]
    # @api public
    def +(other)
      # Built in two steps: a case expression whose branches both construct
      # a SafeString fails to compile when SafeString gets Spinel's unboxed
      # value-type layout (every SafeString in the program travelling only
      # as a keyword argument).
      piece = case other
              when SafeString then other.to_s
              # other.to_s rather than other: in a program that never calls
              # +, Spinel types the unused parameter as an Integer and passed
              # that type on to Html.escape's (test/router.rb caught it).
              else Html.escape(other.to_s)
              end
      SafeString.of(@str + piece)
    end

    # Built here so that every program requiring this file constructs a
    # SafeString with a String. One that never did (an API-only program, a
    # program that never renders) left SafeString#to_s untyped, and with it
    # every `v.to_s` in the program: the parameter narrowing idiom (`s =
    # v.to_s` before a byte scan, Html.escape, Cast.parse_time) then kept the
    # boxed value, whose `getbyte` raises NoMethodError once the openssl
    # package is in the program (spikes/NOTES.md rules 56 and 62).
    EMPTY = SafeString.new("")
  end

  # Building tags in Ruby and in templates (`tag.div`, `content_tag`,
  # `safe_join`, `class_names`, `dom_id`): docs/guide/template-language.md,
  # "The tag builder".
  module Html
    # Elements that have no content and no closing tag.
    # @api public
    VOID_ELEMENTS = %w[area base br col embed hr img input link meta source track wbr]

    # Attributes that are there or not, whatever their value
    # (`disabled="disabled"`): Action View's BOOLEAN_ATTRIBUTES.
    # @api public
    BOOLEAN_ATTRIBUTES = %w[
      allowfullscreen allowpaymentrequest async autofocus autoplay checked compact controls declare default
      defaultchecked defaultmuted defaultselected defer disabled enabled formnovalidate hidden indeterminate inert
      ismap itemscope loop multiple muted nohref nomodule noresize noshade novalidate nowrap open pauseonexit
      playsinline readonly required reversed scoped seamless selected sortable truespeed typemustmatch visible
    ]
    # The same by name, to look one up.
    BOOLEAN_NAMES = { "" => true }
    BOOLEAN_NAMES.delete("")
    BOOLEAN_ATTRIBUTES.each { |name| BOOLEAN_NAMES[name] = true }
    NO_NAMES = Array.new(0) { "" }

    # An element: `Html.tag("a", { href: "/x", class: ["btn", "big"] }, "Go")`
    # is `<a href="/x" class="btn big">Go</a>`. The block's value, when
    # given, is the content instead of `content`. Content that is not a
    # SafeString is escaped; a void element (`br`, `input`, ...) takes none.
    # The attributes are {tag_attributes}'s.
    # @param name [String] the element name, `[a-zA-Z][-a-zA-Z0-9_:.]*`
    # @param attrs [Hash{String, Symbol => Object}]
    # @param content [Object, nil]
    # @return [SafeString]
    # @raise [ArgumentError] for an invalid element or attribute name
    # @raise [RuntimeError] for content in a void element
    # @api public
    def self.tag(name, attrs = {}, content = nil, &block)
      inner = ""
      given = false
      if block
        inner = content_html(block.call)
        given = true
      elsif !content.nil?
        inner = content_html(content)
        given = true
      end
      build_tag(name, attrs, inner, given)
    end

    # Html.tag with the content already HTML (inner; given false for none):
    # what the template helpers call, with a block's output as `inner`.
    # @api private
    def self.build_tag(name, attrs, inner, given)
      tag_name = Key.string_of(name)
      raise ArgumentError, "invalid element name '#{tag_name}'" unless element_name?(tag_name)

      void = void_element?(tag_name)
      raise "#{tag_name} is a void element" if void && given

      attr_text = tag_attributes(attrs)
      return SafeString.of("<#{tag_name}#{attr_text}>") if void
      # A browser drops a newline that the text starts with.
      return SafeString.of("<textarea#{attr_text}>\n#{inner}</textarea>") if tag_name == "textarea"

      SafeString.of("<#{tag_name}#{attr_text}>#{inner}</#{tag_name}>")
    end

    # The attributes of a Hash as HTML, each with its leading space ("" for
    # none), as Rails writes them; every helper's attributes come from here.
    #
    # - nil drops the attribute.
    # - One of BOOLEAN_ATTRIBUTES is written as `disabled="disabled"` for any
    #   value but nil and false.
    # - A Hash for `data:` is one `data-*` attribute for each key that is not
    #   nil, with `_` in the key written `-`. Text, Symbols and numbers are
    #   written as they are, anything else as JSON.
    # - A Hash for `aria:` is the same with `aria-*`, but an Array or a Hash in
    #   it is a list of words, left out when there are none.
    # - An Array or a Hash for `class:` is its words: each text, and each key
    #   whose value is not nil or false.
    # - Any other Array is joined by spaces; any other Hash raises.
    # - All else is its text, `true` and `false` too.
    #
    # Values are escaped; a SafeString keeps its entities and has its `"`
    # escaped.
    #
    # Not named `attributes`: Model#attributes returns a Hash, and one
    # name with two return types corrupts inference (spikes/NOTES.md rule 34).
    # @param attrs [Hash{String, Symbol => Object}]
    # @return [String]
    # @raise [ArgumentError] for an invalid attribute name
    # @api public
    def self.tag_attributes(attrs)
      tag_attributes_without(attrs, NO_NAMES, "")
    end

    # tag_attributes without the names in skip, which a helper reads itself.
    # extra_class joins the class ("" for none).
    # @param skip [Array<String>]
    # @api private
    def self.tag_attributes_without(attrs, skip, extra_class)
      buf = +""
      extra = extra_class
      all = skip.empty?
      # The keys by index: each_key of a Hash of any type goes through an
      # enumerator, which costs more than writing an attribute.
      keys = attrs.keys
      at = 0
      while at < keys.size
        key = keys[at]
        at += 1
        attr_name = key_text(key)
        if all || !skip.include?(attr_name)
          value = attrs[key]
          if attr_name == "class" && !extra.empty?
            given = value.nil? ? "" : class_value(value)
            buf << " class=\"" << given << (given.empty? ? "" : " ") << escape(extra) << "\""
            extra = ""
          else
            buf << attribute_html(attr_name, value)
          end
        end
      end
      buf << " class=\"" << escape(extra) << "\"" unless extra.empty?
      buf
    end

    # The attributes a helper writes itself with the caller's over them, as
    # Rails' helpers do by Hash#update: one that attrs names too has the
    # value from there, in its own place, and nil there drops it. Names in
    # skip are not read from attrs at all.
    # @param own [Hash{String => Object}]
    # @param attrs [Hash{String => Object}] the names as text
    # @param skip [Array<String>]
    # @api private
    def self.tag_attributes_over(own, attrs, skip)
      buf = +""
      own.each_key do |key|
        attr_name = key_text(key)
        over = attrs.key?(attr_name) && !skip.include?(attr_name)
        buf << known_attribute_html(attr_name, over ? attrs[attr_name] : own[attr_name])
      end
      attrs.each_key do |key|
        attr_name = key_text(key)
        buf << attribute_html(attr_name, attrs[key]) unless own.key?(attr_name) || skip.include?(attr_name)
      end
      buf
    end

    # attrs for Rails' `escape: false`: their text is HTML already, but for
    # the quotes around it. As in Rails, a list in `aria:` and the JSON of
    # `data:` are escaped all the same.
    # @return [Hash{String => Object}]
    # @api private
    def self.unescaped(attrs)
      out = Cast.empty_hash
      attrs.each_key do |key|
        attr_name = key_text(key)
        value = attrs[key]
        case value
        when Hash
          if attr_name == "class" then out[attr_name] = raw_items([value], true)
          elsif attr_name == "data" || attr_name == "aria" then out[attr_name] = raw_texts(value)
          else out[attr_name] = value
          end
        when Array then out[attr_name] = raw_items(value, attr_name == "class")
        when Regexp then out[attr_name] = SafeString.of(value.source)
        else out[attr_name] = raw_value(value)
        end
      end
      out
    end

    # @api private
    def self.raw_texts(hash)
      out = Cast.empty_hash
      hash.each_key do |key|
        value = hash[key]
        case value
        when String, Symbol then out[key_text(key)] = raw_value(value)
        else out[key_text(key)] = value
        end
      end
      out
    end

    # @api private
    def self.raw_items(items, words)
      out = [nil, SafeString::EMPTY, 0]
      out.clear
      items.each do |item|
        case item
        when Array then raw_items(item, words).each { |inner| out << inner }
        when Hash
          if words
            item.each_key do |key|
              on = item[key]
              out << SafeString.of(key_text(key)) unless on.nil? || on == false
            end
          else
            out << SafeString.of(ValueText.inspected(item))
          end
        else out << raw_value(item)
        end
      end
      out
    end

    # @api private
    def self.raw_value(value)
      case value
      when nil, true, false, SafeString then value
      else SafeString.of(Key.string_of(value))
      end
    end

    # What one entry of tag_attributes writes: ` name="value"`, several for
    # the Hash of `data:` and `aria:`, "" for none.
    # @api private
    def self.attribute_html(attr_name, value)
      raise ArgumentError, "invalid attribute name '#{attr_name}'" unless attribute_name?(attr_name)

      known_attribute_html(attr_name, value)
    end

    # attribute_html for a name that is the framework's own.
    # @api private
    def self.known_attribute_html(attr_name, value)
      return "" if value.nil?

      if BOOLEAN_NAMES.key?(attr_name)
        return value == false ? "" : " #{attr_name}=\"#{attr_name}\""
      end

      case value
      # Most values: one interpolation.
      when String then return " #{attr_name}=\"#{escape(value.to_s)}\""
      when Regexp then return " #{attr_name}=\"#{escape(value.source)}\""
      when Array
        return " class=\"#{class_value(value)}\"" if attr_name == "class"
      when Hash
        return " class=\"#{class_value(value)}\"" if attr_name == "class"
        return data_attributes(value) if attr_name == "data"
        return aria_attributes(value) if attr_name == "aria"

        raise ArgumentError, "attribute '#{attr_name}' cannot be a Hash"
      end
      " #{attr_name}=\"#{attribute_value(value)}\""
    end

    # @api private
    def self.data_attributes(hash)
      buf = +""
      hash.each_key do |key|
        value = hash[key]
        buf << " " << prefixed_name("data", key) << "=\"" << data_value(value) << "\"" unless value.nil?
      end
      buf
    end

    # @api private
    def self.aria_attributes(hash)
      buf = +""
      hash.each_key do |key|
        value = hash[key]
        list = false
        case value
        when Array, Hash then list = true
        end
        text = ""
        if list
          words = words_of(value)
          text = words.join(" ")
          list = false unless words.empty?
        elsif !value.nil?
          text = attribute_value(value)
        end
        buf << " " << prefixed_name("aria", key) << "=\"" << text << "\"" unless value.nil? || list
      end
      buf
    end

    # "data", :user_id -> "data-user-id"
    # @api private
    def self.prefixed_name(prefix, key)
      name = "#{prefix}-#{key_text(key).tr("_", "-")}"
      raise ArgumentError, "invalid attribute name '#{name}'" unless attribute_name?(name)

      name
    end

    # A value as what stands between an attribute's quotes: a SafeString
    # keeps its entities but has its `"` escaped, since HTML safe as content
    # can still close the attribute; an Array is joined by spaces; the text
    # of anything else is escaped.
    # @api private
    def self.attribute_value(value)
      case value
      when SafeString then escape_quotes(value.to_s)
      when String then escape(value.to_s)
      when Array then list_of(value).join(" ")
      when Hash then escape(ValueText.inspected(value))
      else escape(Key.string_of(value))
      end
    end

    # The items of a list and of the lists in it, nil as "".
    # @api private
    def self.list_of(items)
      out = Array.new(0) { "" }
      items.each do |item|
        case item
        when nil then out << ""
        when Array then list_of(item).each { |text| out << text }
        else out << attribute_value(item)
        end
      end
      out
    end

    # @api private
    def self.class_value(value)
      case value
      when Array, Hash then words_of(value).join(" ")
      else attribute_value(value)
      end
    end

    # The words of a list, of the lists in it, and of each Hash key whose
    # value is not nil or false, escaped. Blank ones are left out; one that
    # is there twice stays so, unlike in class_names.
    # @api private
    def self.words_of(value)
      out = Array.new(0) { "" }
      case value
      when nil, false then nil
      when Array
        value.each { |item| words_of(item).each { |word| out << word } }
      when Hash
        value.each_key do |key|
          on = value[key]
          text = key_text(key)
          out << escape(text) unless on.nil? || on == false || Blank.text?(text)
        end
      else
        out << attribute_value(value) unless Blank.text?(Key.string_of(value))
      end
      out
    end

    # A value of `data:`, as what stands between the quotes.
    # @api private
    def self.data_value(value)
      case value
      when SafeString, String, Symbol, Integer, true, false then attribute_value(value)
      when Float then json_float(value)
      # A BigDecimal, which Rails does not write as JSON.
      when Numeric then attribute_value(value)
      else json_value(json_of(data_plain__view(value)))
      end
    end

    # A value of `data:` as what JSON has: Hashes, lists, text, numbers.
    # cybertrain/render_json.rb puts its own in this one's place, which knows
    # records, times and the like; this is for a program without models.
    # @api private
    def self.data_plain__view(value) = value

    # JSON as Active Support writes it. Not JSON.generate, which writes the
    # text of a Float in another way on each runtime.
    # @api private
    def self.json_of(value)
      case value
      when nil then "null"
      when true then "true"
      when false then "false"
      when Integer then "#{value}"
      when Float then json_float(value)
      when Hash
        parts = Array.new(0) { "" }
        value.each_key { |key| parts << "#{json_string(key_text(key))}:#{json_of(value[key])}" }
        "{#{parts.join(",")}}"
      when Array
        parts = Array.new(0) { "" }
        value.each { |item| parts << json_of(item) }
        "[#{parts.join(",")}]"
      else json_string(Key.string_of(value))
      end
    end

    # @api private
    def self.json_string(text)
      list = Array.new(0) { "" }
      list << text
      json = JSON.generate(list)
      json[1, json.length - 2].to_s
    end

    # 1e-7 as 0.0000001 and 1e20 as 1e+20, from the digits of Float#to_s: a
    # fraction with up to nine zeros after the point, or six places, and a
    # whole number below 1e15 are written out. null for what is no number.
    # @api private
    def self.json_float(value)
      return "null" unless value.finite?
      return "#{value}" if value == 0.0

      d = NumberHelper.parse_number(value, "data")
      digits = d.digits
      n = digits.size
      point = d.point
      sign = d.negative ? "-" : ""
      power = point - 1
      size = power.abs
      return "#{sign}#{digits}#{"0" * (point - n)}.0" if point >= n && size < 15

      if point < n && (n - point < 7 || size < 10)
        return "#{sign}0.#{"0" * -point}#{digits}" if point <= 0

        return "#{sign}#{digits[0, point]}.#{digits[point, n - point]}"
      end
      rest = n > 1 ? ".#{digits[1, n - 1]}" : ""
      "#{sign}#{digits[0, 1]}#{rest}e#{power < 0 ? "-" : "+"}#{size}"
    end

    # JSON between an attribute's quotes: `&`, `<` and `>` as JSON's own
    # escapes, as Active Support writes them, so that the text is safe in a
    # script too; the quotes as entities.
    # @api private
    def self.json_value(json)
      str = json.to_s
      n = str.bytesize
      buf = +""
      start = 0
      i = 0
      while i < n
        b = str.getbyte(i)
        if b == 38 || b == 60 || b == 62 || b == 34 || b == 39
          buf << str.byteslice(start, i - start) if i > start
          case b
          when 38 then buf << "\\u0026"
          when 60 then buf << "\\u003c"
          when 62 then buf << "\\u003e"
          when 34 then buf << "&quot;"
          else buf << "&#39;"
          end
          start = i + 1
        end
        i += 1
      end
      buf << str.byteslice(start, n - start) if n > start
      buf
    end

    # Content for a tag or safe_join: a SafeString as it is, nil as nothing,
    # anything else escaped.
    # @api private
    def self.content_html(value)
      case value
      when nil then ""
      when SafeString then value.to_s
      when Array, Hash then escape(ValueText.inspected(value))
      else escape(value.to_s)
      end
    end

    # @api private
    def self.key_text(key)
      case key
      when Symbol then key.name
      when String then key
      else key.to_s
      end
    end

    # @api private
    def self.void_element?(tag_name)
      i = 0
      while i < VOID_ELEMENTS.size
        return true if VOID_ELEMENTS[i] == tag_name
        i += 1
      end
      false
    end

    # [a-zA-Z][-a-zA-Z0-9_:.]*: elements of HTML, of SVG (`linearGradient`)
    # and of other namespaces (`fb:like`), and custom ones.
    # @api private
    def self.element_name?(text)
      s = text.to_s
      n = s.bytesize
      return false if n == 0

      i = 0
      while i < n
        b = s.getbyte(i)
        letter = (b >= 97 && b <= 122) || (b >= 65 && b <= 90)
        ok = i == 0 ? letter : (letter || (b >= 48 && b <= 57) || b == 45 || b == 46 || b == 58 || b == 95)
        return false unless ok
        i += 1
      end
      true
    end

    # [a-zA-Z_:@][-a-zA-Z0-9_:.@]* (`@click` is Alpine's and Vue's), which
    # leaves no way to break out of the tag.
    # @api private
    def self.attribute_name?(text)
      s = text.to_s
      n = s.bytesize
      return false if n == 0

      i = 0
      while i < n
        b = s.getbyte(i)
        start = (b >= 97 && b <= 122) || (b >= 65 && b <= 90) || b == 95 || b == 58 || b == 64
        ok = i == 0 ? start : (start || (b >= 48 && b <= 57) || b == 45 || b == 46)
        return false unless ok
        i += 1
      end
      true
    end

    # Joins items into HTML, those of a list among them one by one, escaping
    # every item (and the separator) that is not a SafeString:
    # `safe_join([tag.b("a"), "<"], " ")`.
    # @param items [Array]
    # @param sep [String, SafeString]
    # @return [SafeString]
    # @api public
    def self.safe_join(items, sep = "")
      glue = content_html(sep)
      parts = Array.new(0) { "" }
      add_joined(parts, items)
      joined = parts.join(glue)
      SafeString.of(joined)
    end

    # @api private
    def self.add_joined(parts, items)
      items.each do |item|
        case item
        when Time then parts << content_html(item)
        when Array then add_joined(parts, item)
        else parts << content_html(item)
        end
      end
      nil
    end

    # Rails' class_names / token_list: the words of Strings and Symbols, of
    # Arrays (nested too) and of each Hash key whose value is truthy, each
    # word once, in order. `class_names("a", { "b" => true, "c" => false })`
    # is "a b".
    # @return [String]
    # @api public
    def self.class_names(*values)
      class_names_of(values)
    end

    # class_names for an Array of values (the template helper's arguments).
    # @api private
    def self.class_names_of(values)
      words = Array.new(0) { "" }
      add_class_words(words, values)
      text = words.join(" ")
      return text unless text.include?("&") && text.include?(";")

      # As Rails reads them: "a&amp;b", which may be HTML, is the class a&b.
      plain = Array.new(0) { "" }
      words.each { |word| add_words(plain, unescaped_text(word)) }
      plain.join(" ")
    end

    # Text as HTML, but for the character references it has, which stay.
    # @param text [String]
    # @return [String]
    # @api public
    def self.escape_once(text)
      return escape(text) unless text.include?("&")

      out = +""
      n = text.bytesize
      i = 0
      start = 0
      while i < n
        stop = text.getbyte(i) == 38 ? reference_end(text, i) : i
        if stop > i
          out << escape(text.byteslice(start, i - start).to_s)
          out << text.byteslice(i, stop - i).to_s
          i = stop
          start = i
        else
          i += 1
        end
      end
      out << escape(text.byteslice(start, n - start).to_s)
      out
    end

    # The byte after the `;` of a reference (`&amp;`, `&#39;`, `&#x27;`) that
    # starts at i, i itself for none.
    # @api private
    def self.reference_end(text, i)
      j = i + 1
      kind = 0
      if text.getbyte(j) == 35
        j += 1
        kind = 1
        if text.getbyte(j) == 120 || text.getbyte(j) == 88
          j += 1
          kind = 2
        end
      end
      start = j
      while true
        b = text.getbyte(j)
        return i if b.nil?
        return j > start ? j + 1 : i if b == 59

        digit = b >= 48 && b <= 57
        low = b | 32
        fits = digit
        fits = low >= 97 && low <= 122 if kind == 0
        fits = digit || (low >= 97 && low <= 102) if kind == 2
        return i unless fits

        j += 1
      end
    end

    # Text whose signs are written as {.escape} writes them, with the signs.
    # @api private
    def self.unescaped_text(text)
      text.gsub("&lt;", "<").gsub("&gt;", ">").gsub("&quot;", "\"").gsub("&#39;", "'").gsub("&amp;", "&")
    end

    # @api private
    def self.add_class_words(words, values)
      values.each do |value|
        case value
        when nil, false, true then nil
        when Array then add_class_words(words, value)
        when Hash
          value.each_key do |key|
            on = value[key]
            add_words(words, key_text(key)) unless on.nil? || on == false
          end
        else add_words(words, value.to_s)
        end
      end
      nil
    end

    # @api private
    def self.add_words(words, text)
      text.split(" ").each do |word|
        next if word.empty?

        seen = false
        words.each { |w| seen = true if w == word }
        words << word unless seen
      end
      nil
    end

    # The DOM id Rails' dom_id gives a record: "article_12", "new_article"
    # for one without an id yet, "edit_article_12" with a prefix. The record
    # answers model_name and id (a Cybertrain::Model does); as in Rails the
    # id decides, not whether the record is saved, so a record built with an
    # id (set_id) names the element the page rendered for it. No id is 0 (a
    # Model's) or nil (another record-like object's).
    # @param prefix [String] "" for none
    # @return [String]
    # @api public
    def self.dom_id(record, prefix = "")
      Html.dom_id_of(Html.dom_key(Inflector.underscore(record.model_name)), record.id, prefix)
    end

    # A model's underscored name as dom_id writes it: "admin/post" ->
    # "admin_post"; a name without "/" is returned as it is.
    # @api private
    def self.dom_key(underscored)
      underscored.include?("/") ? underscored.tr("/", "_") : underscored
    end

    # dom_id for a record whose key (dom_key) is already known: the template
    # helpers pass the one they remember per model for the request.
    # @api private
    def self.dom_id_of(key, id, prefix)
      if id.nil? || id == 0
        return prefix.empty? ? "new_#{key}" : "#{prefix}_#{key}"
      end

      prefix.empty? ? "#{key}_#{id}" : "#{prefix}_#{key}_#{id}"
    end

    # What `tag` evaluates to in a template: `tag.div(...)` is a method call
    # on it, which Template::Helpers#call_object_method turns into
    # Html.build_tag("div", ...). It has no state; TAG_BUILDER is the one
    # instance. `<%= tag %>` alone prints nothing.
    # @api public
    class TagBuilder
      def to_s = ""
    end

    # @api public
    TAG_BUILDER = TagBuilder.new
  end
end

require "cybertrain/value_text"
