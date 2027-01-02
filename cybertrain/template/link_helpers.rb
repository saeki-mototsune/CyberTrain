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
      # The options button_to reads itself; its type is always submit. Any
      # other is an attribute of the button.
      BUTTON_TO_KEYS = %w[method remote params form form_class authenticity_token type].freeze
      # What the form of button_to has of its own, whatever `form:` says.
      BUTTON_TO_FORM_KEYS = %w[class method action data-remote].freeze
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

        plain = !(remote || options.key?("method") || options.key?("remote") || options.key?("href") ||
                  options.key?("data_confirm"))
        return " href=\"#{Html.attribute_value(url)}\"#{options.empty? ? "" : Html.tag_attributes(options)}" if plain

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
      # (docs/design.md D271).
      def link_options__links(name, args, kwargs, at, own)
        return args.size < at ? NO_ROUTE_OPTIONS : kwargs if args.size <= at

        given = args[at]
        case given
        when nil then return NO_ROUTE_OPTIONS
        when Hash
          HelperOptions.symbols_only!(given, own)
          return HelperOptions.named(given)
        end
        raise ArgumentError, "#{name} takes its attributes as a Hash, got #{FormBuilder.value_text(given)}"
      end

      def no_address__links?(target)
        case target
        when nil then true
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

      def declined__links?(value)
        case value
        when false then true
        else false
        end
      end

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

        keywords = Cybertrain::Gen.keywords__routes(kwargs)
        rest << keywords if rest.size < 3
        rest << Cybertrain::Gen::NO_OPTIONS if rest.size < 3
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
      # as the address leaves the form without an action.
      def button_to(args, kwargs, block, interp, env)
        at = block.nil? ? 1 : 0
        link_arity__links!("button_to", args, kwargs, at)
        address = link_address__links(args, kwargs, at)
        options = link_options__links("button_to", args, kwargs, at + 1, INode::BUTTON_OPTIONS)
        remote = remote_address__links?(address)
        nowhere = declined__links?(address)
        url = nowhere ? "" : address_url__links(remote ? without_remote__links(address) : address)
        verb = button_verb__links(options["method"], address)

        name = block.nil? ? args[0] : nil
        content = ""
        if !block.nil? then content = interp.capture(block, env)
        elsif Helpers.truthy?(name) then content = to_html(name)
        else content = to_html(url)
        end
        attrs = options.empty? ? "" : Html.tag_attributes_without(options, BUTTON_TO_KEYS, "")
        attrs = "#{attrs} data-remote=\"true\"" if remote && !options.key?("data-remote")

        form = button_form__links(options, verb == "get" ? "get" : "post", nowhere ? "" : " action=\"#{Html.attribute_value(url)}\"")
        # `formaction:` is where the button posts instead: both must be this site.
        elsewhere = options["formaction"]
        target = Helpers.truthy?(elsewhere) && !own_token__links(url).empty? ? elsewhere : url
        token = verb == "get" ? "" : token_field__links(options["authenticity_token"], target)
        fields = Helpers.truthy?(options["params"]) ? Helpers.hidden_params(options["params"]) : ""
        SafeString.of("<form#{form}>#{method_field__links(verb)}<button#{attrs} type=\"submit\">#{content}</button>#{token}#{fields}</form>")
      end

      # The attributes of button_to's form.
      def button_form__links(options, method, action)
        given = options["form"]
        css = nil
        rest = ""
        case given
        when nil, false then nil
        when Hash
          form = HelperOptions.named(given)
          css = form["class"]
          rest = Html.tag_attributes_without(form, BUTTON_TO_FORM_KEYS, "")
          unless Helpers.truthy?(options["remote"])
            rest = "#{rest}#{Html.known_attribute_html("data-remote", form["data-remote"])}"
          end
        else raise ArgumentError, "button_to takes the attributes of its form as a Hash, got form: #{FormBuilder.value_text(given)}"
        end
        css = options["form_class"] unless Helpers.truthy?(css)
        named = Helpers.truthy?(css) ? Html.known_attribute_html("class", css) : " class=\"button_to\""
        remote = Helpers.truthy?(options["remote"]) ? " data-remote=\"true\"" : ""
        "#{named} method=\"#{method}\"#{action}#{rest}#{remote}"
      end

      # "delete" of `method: :delete`, else what the address is for.
      def button_verb__links(given, address)
        text = Helpers.truthy?(given) ? lower_text(given) : ""
        return text unless Blank.text?(text)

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

      # The hidden field of `authenticity_token:` for a form that posts to url:
      # none for false, the token given, else the session's.
      def token_field__links(given, url)
        return "" if declined__links?(given) || Cybertrain.config.csrf_declined?

        text = ""
        case given
        when nil, true then text = own_token__links(url)
        else text = FormBuilder.value_text(given)
        end
        return "" if text.empty?

        "<input type=\"hidden\" name=\"authenticity_token\" value=\"#{Html.escape(text)}\">"
      end

      # The session's token for a form that posts to url, "" when that is
      # another site, which must not learn it.
      def own_token__links(url)
        controller = @controller
        return "" if controller.nil? || !Helpers.own_site?(url, controller.request.host)

        session_csrf_token
      end

      # Whether a browser posts to this site: a URL with its host, or one that
      # has none. Where browsers may disagree it is not.
      def self.own_site?(url, host)
        text = FormBuilder.value_text(url)
        case url
        # Its entities stand for characters that are not seen here.
        when SafeString then return false if text.split("?")[0].to_s.include?("&")
        end
        return true if RedirectTarget.internal?(text, host)
        return true if text.empty?

        first = text.getbyte(0).to_i
        # "/" is internal?'s; a browser drops the blanks in front.
        return false if first == 47 || first <= 32 || RedirectTarget.misread?(text)

        !RedirectTarget.scheme?(text)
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
  end
end
