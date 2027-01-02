# Cybertrain::Template::Helpers' fragment caching helpers (D153), defined
# here by reopening the class, for cybertrain/cache: the core's helper
# dispatch (Helpers#helper_call) does not name them, and reaches them
# through CacheFeature (Feature#feature_helper), which calls
# #fragment_cache_helper.
#
#   <% cache post do %>...<% end %>             the block's HTML, cached
#   <% cache_if admin?, post do %>...<% end %>   only when the condition holds
require "cybertrain/model"
require "cybertrain/cache"
require "cybertrain/template/helpers"

module Cybertrain
  module Template
    class Helpers
      # The helper `name` (cache, cache_if or cache_unless) with the helper
      # dispatch's arguments.
      # @return [String] "", the fragment being written into the page
      # @api private
      def fragment_cache_helper(name, args, kwargs, block, interp, env)
        case name
        when "cache_if" then cache_helper(args.drop(1), kwargs, block, interp, env, Helpers.truthy?(args[0]))
        when "cache_unless" then cache_helper(args.drop(1), kwargs, block, interp, env, !Helpers.truthy?(args[0]))
        else cache_helper(args, kwargs, block, interp, env, true)
        end
      end

      # `<% cache post do %>...<% end %>` (D153), as Rails' fragment
      # caching: the block's HTML is kept in Cybertrain::Cache under
      # `views/<template>:<digest>/<key>` (the key a record's
      # cache_key_with_version, an Array's parts joined by "/", or the
      # text) and answered from there while the key holds; `expires_in:`
      # seconds. Renders the block every time when Config#perform_caching
      # is false or the condition of cache_if / cache_unless says so.
      def cache_helper(args, kwargs, block, interp, env, enabled)
        raise ArgumentError, "cache takes a block (<% cache post do %>...<% end %>)" if block.nil?
        raise ArgumentError, "cache takes one key (an Array for several parts)" if args.size > 1
        kwargs.each_key do |k|
          next if k == "expires_in" || k == "skip_digest"

          raise ArgumentError, "cache takes expires_in: and skip_digest: (got #{k}:)"
        end
        # As Rails' helper, it writes into the page itself and answers
        # nothing (""), so `<% cache %>` (the usual spelling) and
        # `<%= cache %>` both show the fragment once.
        interp.append_raw(cached_fragment(args, kwargs, block, interp, env, enabled))
        ""
      end

      def cached_fragment(args, kwargs, block, interp, env, enabled)
        return interp.capture(block, env) unless enabled && Cybertrain.config.perform_caching

        part = args.empty? ? "" : Helpers.fragment_part(args[0])
        skip = Helpers.truthy?(kwargs["skip_digest"])
        key = Helpers.fragment_key(interp.current_template_name, skip ? "" : interp.current_template_digest, part,
                                   FormBuilder.value_text(env["__template_format"]))
        hit = Cybertrain::Cache.read(key)
        return hit unless hit.nil?

        # The fragment is shown to other requests, so no URL in it may start
        # with this one's Host.
        html = lasting_capture__cache(interp, block, env)
        return "" if interp.left_block?

        expires = kwargs["expires_in"]
        seconds = case expires
                  when Integer then expires
                  else 0
                  end
        Cybertrain::Cache.write(key, html, expires_in: seconds)
        html
      end

      def lasting_capture__cache(interp, block, env)
        controller = @controller
        return interp.capture(block, env) if controller.nil?

        before = controller.lasting_urls__routes(true)
        begin
          interp.capture(block, env)
        ensure
          controller.lasting_urls__routes(before)
        end
      end

      # For `render collection:, cached:` (render_helpers.rb).
      # @api private
      def keep_partials__cache? = Cybertrain.config.perform_caching

      # @api private
      def partial_key__cache(template, digest, seed, format)
        Helpers.fragment_key(template, digest, Helpers.fragment_part(seed), format)
      end

      # @api private
      def read_partial__cache(key) = Cybertrain::Cache.read(key)

      # @api private
      def write_partial__cache(key, html)
        Cybertrain::Cache.write(key, html)
        nil
      end

      # `views/posts/show:1a2b3c4d/posts/3-20261215090000000000`; no digest
      # part with skip_digest:. The template's extensions are dropped, but for
      # `posts/show.text` where it is no HTML, and `posts/_line.html+svg` where
      # what it renders is looked up in another format (`format`) than its own:
      # a text has nothing escaped, and may have the same source as the HTML.
      def self.fragment_key(template, digest, part, format)
        name = template
        own = "html"
        dot = name.index(".")
        unless dot.nil?
          rest = name[dot + 1, name.size - dot - 1].to_s
          name = name[0, dot].to_s
          own = rest.delete_suffix(".erb") unless rest == "erb"
        end
        around = format.empty? ? "html" : format
        if around != own then name = "#{name}.#{own}+#{around}"
        elsif own != "html" then name = "#{name}.#{own}"
        end
        name = "#{name}:#{digest}" unless digest.empty?
        part.empty? ? "views/#{name}" : "views/#{name}/#{part}"
      end

      # A cache key's text: a record's cache_key_with_version, an Array's
      # parts joined by "/" (nil parts left out), anything else as text.
      def self.fragment_part(value)
        case value
        when nil then ""
        when Cybertrain::Model then value.cache_key_with_version
        when Array
          parts = Array.new(0) { "" }
          value.each do |v|
            text = case v
                   when nil then ""
                   when Cybertrain::Model then v.cache_key_with_version
                   else v.to_s
                   end
            parts << text unless text.empty?
          end
          parts.join("/")
        else value.to_s
        end
      end
    end
  end
end
