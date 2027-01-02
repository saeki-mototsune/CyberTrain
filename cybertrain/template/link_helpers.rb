# Cybertrain::Template::Helpers' links and one-button forms: link_to and its
# conditions, mail_to, phone_to, sms_to and button_to, with the arguments and
# the HTML of Action View 8.1. cybertrain/template/helpers.rb dispatches to
# them.
#
# In Ruby the keywords of a call are its last argument, a Hash. So they are
# the attributes only when the address stands before them, and the address
# when nothing does:
#
#   link_to "All", posts_path, class: "nav"
#   link_to posts_path, class: "nav" do ... end
#   link_to "All", controller: :posts, action: :index
require "cybertrain/blank"
require "cybertrain/redirect_target"
require "cybertrain/template/helpers"

module Cybertrain
  module Template
    class Helpers
      # The methods a browser's form cannot send.
      HIDDEN_VERBS = %w[patch put delete].freeze

      MAIL_TO_KEYS = %w[cc bcc body subject reply_to].freeze
      # The address is the href, whatever href: says, as in Rails.
      MAIL_TO_OWN_KEYS = (MAIL_TO_KEYS + ["href"]).freeze
      PHONE_TO_KEYS = %w[country_code href].freeze
      SMS_TO_KEYS = %w[country_code body href].freeze

      private

      # --- links -------------------------------------------------------------

      # link_to(name, address, attributes), or link_to(address, attributes)
      # with a block for the content. The address is what url_for takes, and
      # `link_to post` goes to the post. Without an address it is the
      # request's own page; without a name it is its own text.
      def link_to(args, kwargs, block, interp, env)
        at = block.nil? ? 1 : 0
        link_arity__links!("link_to", args, kwargs, at)
        address = link_address__links(args, kwargs, at)
        options = link_options__links("link_to", args, kwargs, at + 1, INode::LINK_OPTIONS)
        name = block.nil? ? args[0] : nil
        target = Helpers.truthy?(address) ? address : nil
        target = name if no_address__links?(target) && named_record__links?(name)
        remote = remote_address__links?(target)
        url = address_url__links(remote ? without_remote__links(target) : target)
        content = ""
        if !block.nil? then content = interp.capture(block, env)
        elsif Helpers.truthy?(name) then content = to_html(name)
        else content = to_html(url)
        end
        SafeString.of("<a#{link_attributes__links(url, options, remote)}>#{content}</a>")
      end

      # The attributes of a link to url. `href:` replaces the address,
      # `method:` and `remote:` are data-method and data-remote, which
      # JavaScript of the page (rails-ujs, Turbo) has to read: without any
      # the link is a GET.
      def link_attributes__links(url, options, remote)
        # A class alone, as most links have, without the walk over the names.
        if options.size == 1 && !remote && options.key?("class")
          return " href=\"#{Html.attribute_value(url)}\"#{Html.known_attribute_html("class", options["class"])}"
        end

        return special_link__links(url, options, true) if remote

        buf = +" href=\"#{Html.attribute_value(url)}\""
        special = false
        options.each do |key, value|
          name = "#{key}"
          case name
          when "method", "remote", "href", "data_confirm" then special = true
          else buf << Html.attribute_html(name, value)
          end
        end
        special ? special_link__links(url, options, false) : buf
      end

      # link_attributes__links with an option that is no attribute as it
      # stands.
      def special_link__links(url, options, remote)
        attrs = HelperOptions.named(options)
        asked = attrs.delete("remote")
        attrs["data-remote"] = "true" if remote || Helpers.truthy?(asked)
        confirm = attrs.delete("data_confirm")
        attrs["data-confirm"] = confirm unless confirm.nil?
        verb = attrs.delete("method")
        if Helpers.truthy?(verb)
          attrs["rel"] = nofollow__links(attrs["rel"]) unless lower_text(verb) == "get"
          attrs["data-method"] = verb
        end
        href = attrs.delete("href")
        "#{Html.known_attribute_html("href", Helpers.truthy?(href) ? href : url)}#{Html.tag_attributes(attrs)}"
      end

      # url_for, but an address marked as HTML keeps its entities, as in Rails.
      def address_url__links(target)
        case target
        when SafeString then return target
        end
        url_for(target)
      end

      # A `rel:` with nofollow, which keeps a crawler from a link that changes
      # something.
      def nofollow__links(rel)
        words = ""
        case rel
        when nil, false then words = ""
        when Array then words = FormBuilder.text_list(rel).join(" ")
        else words = FormBuilder.value_text(rel)
        end
        return words if words.include?("nofollow")

        Blank.text?(words) ? "nofollow" : "#{words} nofollow"
      end

      # More arguments than the address at `at` and the attributes after it.
      def link_arity__links!(name, args, kwargs, at)
        given = args.size + (kwargs.empty? ? 0 : 1)
        return nil if given <= at + 2 && args.size >= at

        takes = at == 0 ? "an address and its attributes, with a block for the text" : "a name, an address and attributes"
        raise ArgumentError, "wrong number of arguments for '#{name}' (given #{given}): it takes #{takes}"
      end

      # The address: the argument in its place, else the keywords, else nil.
      def link_address__links(args, kwargs, at)
        return args[at] if args.size > at
        return nil if kwargs.empty?

        Cybertrain::Gen.keywords__routes(kwargs)
      end

      # The attributes, with their names as text, whose place is `at`. A name
      # in `own` is an option of the helper, which text never names
      # (docs/design.md D271). Each way out is a Hash of one type, which makes
      # reading it cheap: NO_ROUTE_OPTIONS and nil are none.
      def link_options__links(name, args, kwargs, at, own)
        return kwargs if args.size == at

        given = args.size < at ? nil : args[at]
        return Cast.empty_hash if given.nil?
        unless given.is_a?(Hash)
          raise ArgumentError, "#{name} takes its attributes as a Hash, got #{FormBuilder.value_text(given)}"
        end

        HelperOptions.symbols_only!(given, own)
        HelperOptions.named(given)
      end

      def no_address__links?(target)
        return true if target.nil?

        case target
        when Hash then target.empty?
        else false
        end
      end

      # Whether name is a record, or a form object.
      def named_record__links?(name)
        case name
        when nil, String, SafeString, Symbol, Integer then false
        when Cybertrain::Model then true
        else !record_of__form(name).nil?
        end
      end

      # `remote: true` in a Hash that is an address.
      def remote_address__links?(target)
        on = false
        case target
        when Hash
          target.each do |key, value|
            on = Helpers.truthy?(value) if key.is_a?(Symbol) && Key.string_of(key) == "remote"
          end
        end
        on
      end

      def without_remote__links(target)
        out = Cybertrain::Gen::NO_OPTIONS.dup
        target.each { |key, value| out[key] = value unless key.is_a?(Symbol) && Key.string_of(key) == "remote" }
        out
      end

      # Ruby truthiness of a template value, as a Boolean.
      def self.truthy?(value) = value ? true : false

      # Whether value is false. `==` of a value of any type costs more.
      def declined__links?(value) = !value && !value.nil?

      # link_to_if(condition, name, address, attributes) (wanted is true) and
      # link_to_unless (false): the link when the condition is what is wanted,
      # else what the block makes of the name, address and attributes, else
      # the name alone, escaped.
      def link_to_condition(name, args, kwargs, wanted, block, interp, env)
        given = args.size + (kwargs.empty? ? 0 : 1)
        raise ArgumentError, "wrong number of arguments for '#{name}' (given #{given})" if args.size < 2 || given > 4

        rest = args.drop(1)
        return link_to(rest, kwargs, nil, interp, env) if Helpers.truthy?(args[0]) == wanted
        return SafeString.of(to_html(args[1])) if block.nil?

        several = block.ib.ikind == INode::K_PARAMS ? block.ib.iint == 1 : block.inames.size > 1
        return SafeString.of(interp.capture(block, env, args[1])) unless several

        # Hashes of its own: the block may write to them.
        rest << Cybertrain::Gen.keywords__routes(kwargs).dup if rest.size < 3
        rest << Cybertrain::Gen::NO_OPTIONS.dup if rest.size < 3
        SafeString.of(interp.capture(block, env, rest))
      end

      # link_to_unless_current(name, address, attributes).
      def link_to_unless_current(args, kwargs, block, interp, env)
        link_arity__links!("link_to_unless_current", args, kwargs, 1)
        here = current_page?([link_address__links(args, kwargs, 1)], NO_ROUTE_OPTIONS)
        given = [here]
        args.each { |value| given << value }
        link_to_condition("link_to_unless_current", given, kwargs, false, block, interp, env)
      end

      # --- mail, telephone, text message ---------------------------------------

      # mail_to(email, name = nil, cc:, bcc:, body:, subject:, reply_to:,
      # **attributes): Rails' order of the query (cc, bcc, body, subject,
      # reply-to), each value percent-encoded.
      def mail_to_helper(args, kwargs, block, interp, env)
        options = contact_options__links(args, kwargs)
        extras = Array.new(0) { "" }
        MAIL_TO_KEYS.each do |key|
          text = contact_value__links(options[key])
          extras << "#{key.tr("_", "-")}=#{text}" unless text.empty?
        end
        query = extras.empty? ? "" : "?#{extras.join("&")}"
        address = TextHelper.url_encode(FormBuilder.value_text(args[0])).gsub("%40", "@")
        attrs = Html.tag_attributes_without(options, MAIL_TO_OWN_KEYS, "")
        contact_link__links("mail_to", "mailto:#{address}#{query}", attrs, args, kwargs, block, interp, env)
      end

      # phone_to(number, name = nil, country_code:, **attributes).
      def phone_to__links(args, kwargs, block, interp, env)
        options = contact_options__links(args, kwargs)
        attrs = Html.tag_attributes_without(options, PHONE_TO_KEYS, "")
        href = "tel:#{contact_number__links(args, options)}"
        contact_link__links("phone_to", href, attrs, args, kwargs, block, interp, env)
      end

      # sms_to(number, name = nil, country_code:, body:, **attributes).
      def sms_to__links(args, kwargs, block, interp, env)
        options = contact_options__links(args, kwargs)
        text = contact_value__links(options["body"])
        body = text.empty? ? "" : "?&body=#{text}"
        attrs = Html.tag_attributes_without(options, SMS_TO_KEYS, "")
        href = "sms:#{contact_number__links(args, options)};#{body}"
        contact_link__links("sms_to", href, attrs, args, kwargs, block, interp, env)
      end

      # The options of these three may stand where the name would.
      def contact_options__links(args, kwargs) = HelperOptions.merged(args, kwargs, args.size == 3 ? 2 : -1)

      def contact_number__links(args, options)
        code = contact_value__links(options["country_code"])
        number = TextHelper.url_encode(FormBuilder.value_text(args[0]))
        code.empty? ? number : "+#{code}#{number}"
      end

      # An option in a URL, "" for a blank one.
      def contact_value__links(value)
        return "" unless Helpers.truthy?(value)

        text = FormBuilder.value_text(value)
        Blank.text?(text) ? "" : TextHelper.url_encode(text)
      end

      # The content is the block's, else the name, else the address as given.
      def contact_link__links(helper, href, attrs, args, kwargs, block, interp, env)
        given = HelperOptions.positional(args, kwargs, args.size == 3 ? 2 : -1)
        helper_arity!(helper, given, 1, 2)
        content = ""
        if !block.nil? then content = interp.capture(block, env)
        elsif given.size > 1 && Helpers.truthy?(given[1]) then content = to_html(given[1])
        else content = to_html(given[0])
        end
        SafeString.of("<a href=\"#{Html.escape(href)}\"#{attrs}>#{content}</a>")
      end

      # --- a button that is a form ----------------------------------------------

      # button_to(name, address, options), or button_to(address, options) with
      # a block for the button's content: a form of its own around one button.
      # `method:` is the record's when there is none (patch for a saved one),
      # else post; `params:` are hidden fields; `form:` holds the attributes
      # of the form and `form_class:` its class; `authenticity_token:` is
      # false for no token, or a token. All else goes on the button. `false`
      # as the address leaves the form without an action. `data_confirm:` is
      # data-confirm, as on a link.
      def button_to(args, kwargs, block, interp, env)
        at = block.nil? ? 1 : 0
        link_arity__links!("button_to", args, kwargs, at)
        address = link_address__links(args, kwargs, at)
        options = link_options__links("button_to", args, kwargs, at + 1, INode::BUTTON_OPTIONS)
        remote = remote_address__links?(address)
        nowhere = declined__links?(address)
        url = nowhere ? "" : address_url__links(remote ? without_remote__links(address) : address)
        parts = ButtonParts.new(options)
        verb = button_verb__links(parts.verb, address)

        name = block.nil? ? args[0] : nil
        content = ""
        if !block.nil? then content = interp.capture(block, env)
        elsif Helpers.truthy?(name) then content = to_html(name)
        else content = to_html(url)
        end
        attrs = remote && !parts.data_remote ? "#{parts.attributes} data-remote=\"true\"" : parts.attributes

        written = Html.attribute_value(url)
        form = button_form__links(parts, verb == "get" ? "get" : "post", nowhere ? "" : " action=\"#{written}\"")
        # A `formaction:`, in any case of its letters, is where the button posts
        # instead: one on another site leaves the form without the token.
        target = written
        parts.posts_to.each { |other| target = other unless posts_here__links?(other) }
        token = verb == "get" ? "" : token_field__links(parts.token, target)
        fields = Helpers.truthy?(parts.params) ? Helpers.hidden_params(parts.params) : ""
        SafeString.of("<form#{form}>#{method_field__links(verb)}<button#{attrs} type=\"submit\">#{content}</button>#{token}#{fields}</form>")
      end

      # The attributes of button_to's form.
      def button_form__links(parts, method, action)
        given = parts.form
        remote = Helpers.truthy?(parts.remote)
        css = parts.form_class
        rest = ""
        if Helpers.truthy?(given)
          unless given.is_a?(Hash)
            shown = FormBuilder.value_text(given)
            raise ArgumentError, "button_to takes the attributes of its form as a Hash, got form: #{shown}"
          end
          named = HelperOptions.named(given)
          named.each { |key, value| css = value if value && HeaderName.lower("#{key}") == "class" }
          rest = form_attributes__links(named, remote)
        end
        css_html = Helpers.truthy?(css) ? Html.known_attribute_html("class", css) : " class=\"button_to\""
        "#{css_html} method=\"#{method}\"#{action}#{rest}#{remote ? " data-remote=\"true\"" : ""}"
      end

      # `form:` of button_to but for what the form has of its own. The names of
      # attributes have no case: a second `ACTION` is one more address.
      def form_attributes__links(named, remote)
        buf = +""
        named.each do |key, value|
          name = "#{key}"
          lower = "#{HeaderName.lower(name)}"
          case lower
          when "class", "method", "action" then nil
          when "data-remote" then buf << Html.known_attribute_html("data-remote", value) unless remote
          when "data" then buf << Html.attribute_html(name, remote ? Helpers.without_data_remote(value) : value)
          else buf << Html.attribute_html(name, value)
          end
        end
        buf
      end

      # The Hash of `data:` but for `remote`, which the form writes itself;
      # any other value as it is.
      def self.without_data_remote(value)
        return value unless Helpers.data_remote?(value)

        out = Cast.empty_hash
        HelperOptions.named(value).each { |key, inner| out[key] = inner unless HeaderName.lower("#{key}") == "remote" }
        out
      end

      # Whether `data:` has a `remote` that is written.
      def self.data_remote?(value)
        found = false
        case value
        when Hash
          value.each { |key, inner| found = true if !inner.nil? && HeaderName.lower(Key.string_of(key)) == "remote" }
        end
        found
      end

      # "delete" of `method: :delete`, else what the address is for.
      def button_verb__links(given, address)
        if Helpers.truthy?(given)
          name = "#{given}"
          case name
          when "delete" then return "delete"
          when "post" then return "post"
          when "patch" then return "patch"
          when "put" then return "put"
          when "get" then return "get"
          end
          text = "#{lower_text(name)}"
          return text unless Blank.text?(text)
        end

        saved = false
        case address
        when nil, false, String, SafeString, Symbol, Hash then saved = false
        else
          record = form_record(address)
          saved = record.persisted? unless record.nil?
        end
        saved ? "patch" : "post"
      end

      # The hidden field for a method that a browser's form cannot send.
      def method_field__links(verb)
        HIDDEN_VERBS.include?(verb) ? "<input type=\"hidden\" name=\"_method\" value=\"#{verb}\">" : ""
      end

      # The hidden field of `authenticity_token:` for a form that posts to
      # address: none for false, the token given, else the session's.
      def token_field__links(given, address)
        return "" if declined__links?(given) || Cybertrain.config.csrf_declined?

        text = ""
        case given
        when nil, true then text = own_token__links(address)
        else text = FormBuilder.value_text(given)
        end
        return "" if text.empty?

        "<input type=\"hidden\" name=\"authenticity_token\" value=\"#{Html.escape(text)}\">"
      end

      # The session's token for a form that posts to address, "" when that is
      # another site, which must not learn it. Some addresses of this site get
      # none either, as they cannot be told from another's: one that starts
      # with a blank (" /x"), one with a backslash or a control character
      # before its query ("/x\\y"), one marked as HTML with an entity in its
      # path that Html.escape does not write, one whose bytes are no text, and
      # another subdomain of the application's.
      # `authenticity_token:` gives such a form its token.
      #
      # Here and below address is the HTML written between the attribute's
      # quotes, not the value it was made from: a list, say, is written as its
      # items, and what is checked must be what the browser reads.
      def own_token__links(address) = posts_here__links?(address) ? session_csrf_token : ""

      def posts_here__links?(address)
        controller = @controller
        return false if controller.nil?

        Helpers.own_path?(address) || Helpers.own_site?(address, controller.request.host)
      end

      # Whether address is a plain path, which needs no look at the request's
      # host.
      def self.own_path?(address)
        text = "#{address}"
        return false unless text.getbyte(0) == 47 && text.getbyte(1) != 47

        text.valid_encoding? && !text.include?("&") && !RedirectTarget.misread?(text)
      end

      # Whether a browser posts to this site: a URL with its host, or one that
      # has none. Where browsers may disagree it is not.
      def self.own_site?(address, host)
        html = "#{address}"
        return false if !html.valid_encoding? || Helpers.unread_entity?(html)

        text = Helpers.without_entities(html)
        return true if RedirectTarget.internal?(text, host)
        return true if text.empty?

        first = text.getbyte(0).to_i
        # "/" is internal?'s; a browser drops the blanks in front.
        return false if first == 47 || first <= 32 || RedirectTarget.misread?(text)

        !RedirectTarget.scheme?(text)
      end

      # Whether an address has an entity before its query that Html.escape does
      # not write: it stands for a character that is not seen here.
      def self.unread_entity?(html)
        return false unless html.include?("&")

        path = html.split("?")[0].to_s
        path.gsub("&amp;", "").gsub("&quot;", "").gsub("&#39;", "").gsub("&lt;", "").gsub("&gt;", "").include?("&")
      end

      # The text of which Html.escape makes html.
      def self.without_entities(html)
        return html unless html.include?("&")

        # "&amp;" last: what it leaves is no entity.
        html.gsub("&quot;", "\"").gsub("&#39;", "'").gsub("&lt;", "<").gsub("&gt;", ">").gsub("&amp;", "&")
      end

      # The hidden fields of `params:`, by name: a level of a Hash is
      # `a[b]`, an item of a list `a[]`.
      def self.hidden_params(params)
        names = Array.new(0) { "" }
        fields = Array.new(0) { "" }
        Helpers.add_params(names, fields, "", params)
        order = Array.new(names.size) { |i| i }
        # By place too: the items of a list have one name and keep their order.
        order.sort! do |a, b|
          by_name = names[a] <=> names[b]
          by_name == 0 ? a <=> b : by_name
        end
        order.map { |i| fields[i] }.join
      end

      def self.add_params(names, fields, name, value)
        case value
        when Params then Helpers.add_params(names, fields, name, value.to_h)
        when Hash
          value.each do |key, inner|
            text = Key.string_of(key)
            Helpers.add_params(names, fields, name.empty? ? text : "#{name}[#{text}]", inner)
          end
        when Array then value.each { |inner| Helpers.add_params(names, fields, "#{name}[]", inner) }
        else
          text = nil
          case value
          when nil then text = nil
          when Cybertrain::Model then text = "#{value.to_param}"
          else text = FormBuilder.value_text(value)
          end
          names << name
          fields << "<input type=\"hidden\" name=\"#{Html.escape(name)}\"#{Html.known_attribute_html("value", text)}>"
        end
        nil
      end
    end

    # The options of button_to, read in one walk over their names: what it
    # reads itself, and the HTML of the button's attributes. Its type is
    # always submit.
    # @api private
    class ButtonParts
      NONE = Array.new(0) { "" }.freeze
      # ` formaction="`, whose length is the same in any case of its letters.
      FORMACTION_START = 13

      attr_reader :verb, :remote, :params, :form, :form_class, :token, :attributes, :data_remote
      # @return [Array<String>] the addresses of `formaction:`, as they are
      #   written between the quotes
      attr_reader :posts_to

      def initialize(options)
        @verb = nil
        @remote = nil
        @params = nil
        @form = nil
        @form_class = nil
        @token = nil
        @data_remote = false
        @posts_to = NONE
        buf = +""
        confirm = nil
        named_confirm = nil
        options.each do |key, value|
          name = "#{key}"
          case name
          when "class" then buf << Html.known_attribute_html("class", value)
          when "method" then @verb = value
          when "data_confirm" then confirm = value
          when "data-confirm" then named_confirm = value
          when "params" then @params = value
          when "form" then @form = value
          when "form_class" then @form_class = value
          when "remote" then @remote = value
          when "authenticity_token" then @token = value
          when "type" then nil
          else
            @data_remote = true if name == "data-remote" || (name == "data" && Helpers.data_remote?(value))
            html = Html.attribute_html(name, value)
            if name.size == 10 && !html.empty? && HeaderName.lower(name) == "formaction"
              @posts_to += [html.byteslice(FORMACTION_START, html.bytesize - FORMACTION_START - 1).to_s]
            end
            buf << html
          end
        end
        # data_confirm: before "data-confirm", as on a link.
        buf << Html.known_attribute_html("data-confirm", confirm.nil? ? named_confirm : confirm)
        @attributes = buf
      end
    end
  end
end
