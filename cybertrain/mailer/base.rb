# Cybertrain::Mailer::Base -- mailer classes, as Rails writes them
# (docs/design.md D98):
#
#     class ApplicationMailer < Cybertrain::Mailer::Base
#       default from: "notifications@example.com"
#       layout "mailer"
#     end
#
#     class UserMailer < ApplicationMailer
#       def welcome
#         @user = params[:user]
#         attachments["terms.pdf"] = File.binread("public/terms.pdf")
#         mail(to: @user.email_address, subject: "Welcome")
#       end
#     end
#
#     UserMailer.with(user: user).welcome.deliver_later
#
# Spinel has no method_missing, so `UserMailer.welcome` and `.with` are not
# found at run time: gen reads app/mailers as text (Gen::MailerScan) and
# writes them into gen/mailers.rb, with the class's view path, layout,
# default sender and the `view_assigns` its views read (Gen::MailersEmitter).
# This file is the base those generated methods call. It renders through
# Cybertrain::Views (the core), so cybertrain/mailer.rb, which sends mail
# with or without the framework, does not load it: gen/app.rb requires it
# before the mailers when app/mailers holds a mailer class, and
# `require "cybertrain"` loads it.
require "cybertrain/mailer"
require "cybertrain/cast"
require "cybertrain/views"
require "cybertrain/template/helper_owner"
require "cybertrain/mailer/delivery"
require "cybertrain/mailer/formats"
require "cybertrain/i18n"

module Cybertrain
  class Mailer
    # The base of an application's mailers (`ApplicationMailer <
    # Cybertrain::Mailer::Base`; a Rails application's may call it
    # ActionMailer::Base). An action is a public instance method that ends
    # with {#mail}; `spin run gen` writes the class methods of its name, so
    # `UserMailer.welcome(user)` and `UserMailer.with(user: user).welcome`
    # answer its mail ({MailDelivery}), which is built when it is read or
    # delivered, to `deliver_now` or `deliver_later`.
    #
    # The class methods below are declarations gen reads; the file's own class
    # body runs them for nothing. A subclass inherits them, and a concern of
    # app/mailers/concerns makes them in its `included do`. Where one takes a
    # method's name it takes a lambda or a block too.
    # @api public
    class Base < Template::HelperOwner
      # What `mail` reads besides the headers of the message.
      OPTIONS = %w[Body Content-Type Template-Name Template-Path Charset].freeze
      # Rails' options that have no meaning here.
      UNKNOWN_OPTIONS = %w[Delivery-Method Delivery-Method-Options Parts-Order Mime-Version].freeze

      # Headers and options of every {#mail} that gives none of its own, read
      # each time a mail is built: a value, or a lambda run in the mailer.
      # @example
      #   default from: "Shop <shop@example.com>", reply_to: -> { support_address }
      #   default "X-Entity" => "shop"
      # @return [nil]
      # @api public
      def self.default(options = {}) = nil

      # `layout "mailer"`: the views are wrapped in
      # app/views/layouts/mailer.html.erb and mailer.text.erb (each when it
      # exists). `layout false` wraps them in none; a Symbol or a lambda
      # answers the name for each mail.
      # @return [nil]
      # @api public
      def self.layout(name = nil) = nil

      # Methods run before the action, in the order declared. One that calls
      # {#mail} ends it: the action and the after callbacks do not run.
      # @example
      #   before_action :set_user, only: %i[welcome reset], if: :signed_up?
      # @return [nil]
      # @api public
      def self.before_action(*names, **options) = nil

      # Methods run after the action, the last declared first; `headers` and
      # `message` still change the mail.
      # @return [nil]
      # @api public
      def self.after_action(*names, **options) = nil

      # Methods that run the action, and the callbacks declared after them,
      # by `yield`.
      # @return [nil]
      # @api public
      def self.around_action(*names, **options) = nil

      # Takes an inherited callback back, for `only:` or `except:` some actions.
      # @return [nil]
      # @api public
      def self.skip_before_action(*names, **options) = nil

      # @return [nil]
      # @api public
      def self.skip_after_action(*names, **options) = nil

      # @return [nil]
      # @api public
      def self.skip_around_action(*names, **options) = nil

      # Methods run before the mail is delivered, in the order declared;
      # `throw :abort` stops it.
      # @example
      #   before_deliver :check_recipient, if: :outside?
      # @return [nil]
      # @api public
      def self.before_deliver(*names, **options) = nil

      # Methods run after the mail is delivered, the last declared first.
      # @return [nil]
      # @api public
      def self.after_deliver(*names, **options) = nil

      # Methods that deliver the mail by `yield`.
      # @return [nil]
      # @api public
      def self.around_deliver(*names, **options) = nil

      # {Mailer.deliveries}: what the tests' delivery method keeps.
      # @return [Array<MailMessage>]
      # @api public
      def self.deliveries = Mailer.deliveries

      # {Mailer.register_interceptor}
      # @return [nil]
      # @api public
      def self.register_interceptor(interceptor) = Mailer.register_interceptor(interceptor)

      # {Mailer.register_observer}
      # @return [nil]
      # @api public
      def self.register_observer(observer) = Mailer.register_observer(observer)

      # {Mailer.perform_deliveries}, the same for every mailer.
      # @return [Boolean]
      # @api public
      def self.perform_deliveries = Mailer.perform_deliveries

      # @api public
      def self.perform_deliveries=(value)
        Mailer.perform_deliveries = value
      end

      # What to do about an exception of an action, a callback or the delivery: the method
      # of `with:`, or the block. The last declared that matches takes it; the
      # mail is the one built before it, or none.
      # @example
      #   rescue_from Cybertrain::RecordNotFound, with: :skip
      # @return [nil]
      # @api public
      def self.rescue_from(*errors, **options) = nil

      # Methods of the mailer its views call.
      # @return [nil]
      # @api public
      def self.helper_method(*names) = nil

      # Every module of app/helpers is in every view, so this names nothing
      # that is not there already.
      # @return [nil]
      # @api public
      def self.helper(*modules) = nil

      def initialize
        seed = { mailer: nil }
        seed.clear
        @params = seed
        @mailer_action = ""
        @attachments = Attachments.new
        @mail_message = MailMessage.new(to: "", subject: "", body: "")
        @mail_message.mail_perform_deliveries = Mailer.perform_deliveries
        @mail_headers = MailHeaders.new(@mail_message)
        @mail_called = false
        @mail_rendered = false
        @mail_halted = false
        @mail_format = "html"
      end

      # What `UserMailer.with(user: user, url: url)` was given, by Symbol
      # (`params[:user]`); empty without `with`.
      # @return [Hash{Symbol => Object}]
      # @api public
      def params
        @params
      end

      # The files of the mail this action builds: `attachments["x.pdf"] =
      # bytes`, `attachments.inline["logo.png"] = bytes`. Set them before
      # {#mail}.
      # @return [Attachments]
      # @api public
      def attachments
        @attachments
      end

      # The headers of the mail this action builds, before or after {#mail}.
      # @example
      #   headers["List-Unsubscribe"] = "<#{unsubscribe_url(token)}>"
      #   headers "Message-ID" => comment.message_id, "References" => thread_ids
      # @param given [Hash] headers to set
      # @return [MailHeaders]
      # @raise [ArgumentError] for a value with a line break
      # @api public
      def headers(given = {})
        given.each { |name, value| @mail_message.set_header(name, value) }
        @mail_headers
      end

      # The mail this action builds, as far as it is.
      # @return [MailMessage]
      # @api public
      def message
        @mail_message
      end

      # The action being run ("welcome"), as Rails' action_name.
      # @return [String]
      # @api public
      def action_name
        @mailer_action
      end

      # Builds the mail: its headers, the bodies rendered from
      # `app/views/<mailer_path>/<action>.text.erb` and `.html.erb` (both:
      # multipart/alternative; one: that part alone), each in the class's
      # layout when it has one with that extension, with the action's
      # instance variables, and the attachments set so far. What the class's
      # `default` has and this call does not is taken from there. With `body:`
      # no view is read: the text is the body. With a block only the parts it
      # names are written. Called without anything after a mail was built, it
      # answers that one.
      # @example
      #   mail(to: @user.email_address, subject: "Welcome")
      # @example The parts by hand
      #   mail(to: @user.email_address) do |format|
      #     format.html                       # the view, as without a block
      #     format.text { render plain: "Hello #{@user.name}" }
      #   end
      # @param headers [Hash] `to:`, `cc:`, `bcc:`, `reply_to:` and `from:`
      #   (an address, several separated by commas, or an Array of them),
      #   `subject:` (without one: the dictionary's
      #   `<mailer>.<action>.subject`, else the action's name humanized,
      #   {#default_i18n_subject}), any other header by its name, and the
      #   options `body:` (a plain text, or HTML with `content_type:
      #   "text/html"`), `template_name:` (the view's name instead of the
      #   action's) and `template_path:` (its directory instead of the
      #   class's, or an Array to look in)
      # @yieldparam format [MailFormats]
      # @return [MailMessage]
      # @raise [Cybertrain::Template::MissingTemplate] when the action has
      #   neither view
      # @raise [ArgumentError] for a header with a line break
      # @api public
      def mail(headers = {})
        return @mail_message if @mail_called && headers.empty? && !block_given?

        given = mail_options(headers)
        given.each { |name, value| @mail_message.set_header(name, value) unless OPTIONS.include?(name) }
        @mail_message.mail_subject = default_i18n_subject.to_s if given["Subject"].nil?
        if block_given?
          formats = MailFormats.new(self, mail_views(given))
          yield formats
          @mail_message.mail_html = formats.html_part
          @mail_message.mail_body = formats.text_part
        elsif !given["Body"].nil?
          html = Base.html_body?(given["Content-Type"].to_s)
          @mail_message.mail_html = html ? given["Body"].to_s : ""
          @mail_message.mail_body = html ? "" : given["Body"].to_s
        else
          render_parts(mail_views(given))
        end
        @mail_message.mail_attachments = @attachments.attachment_list
        @mail_called = true
        @mail_message
      end

      # `mail`'s arguments and the class's defaults, by Mailer.header_title's
      # name.
      # @return [Hash{String => Object}]
      def mail_options(headers)
        given = Cast.empty_hash
        headers.each { |name, value| given[Mailer.header_title(name)] = value }
        mailer_default_names.each { |name| given[name] = mailer_default(name) unless given.key?(name) }
        UNKNOWN_OPTIONS.each do |name|
          next unless given.key?(name)

          message = "mail takes no #{name.downcase.tr("-", "_")}: (#{mailer_class_name}##{@mailer_action})"
          raise ArgumentError, message
        end
        given
      end

      # The views the options name, without their format, in the order they
      # are looked for.
      # @return [Array<String>]
      def mail_views(given)
        name = given["Template-Name"].to_s
        name = @mailer_action if name.empty?
        paths = given["Template-Path"]
        dirs = Array.new(0) { "" }
        if paths.is_a?(Array)
          paths.each { |dir| dirs << dir.to_s }
        elsif paths.to_s.empty?
          dirs << mailer_path
        else
          dirs << paths.to_s
        end
        dirs.map { |dir| "#{dir}/#{name}" }
      end

      # Both parts from their views.
      def render_parts(views)
        html_view = find_view(views, "html")
        text_view = find_view(views, "text")
        if html_view.empty? && text_view.empty?
          raise Template::MissingTemplate, missing_view("#{views[0]}.html.erb or #{views[0]}.text.erb")
        end

        @mail_message.mail_html = html_view.empty? ? "" : render_view(html_view, "html", mailer_layout)
        @mail_message.mail_body = text_view.empty? ? "" : render_view(text_view, "text", mailer_layout)
        nil
      end

      def missing_view(names) = "Missing template #{names} for #{mailer_class_name}##{@mailer_action}"

      # The first of the views that there is in `format`, in the directories
      # of app/views the class looks in; "" for none.
      def find_view(views, format)
        views.each do |view|
          mailer_view_dirs.each do |dir|
            file = "#{dir}#{view}.#{format}.erb"
            return file if Views.view_exists?(file)
          end
        end
        ""
      end

      def render_view(file, format, layout)
        @mail_rendered = true
        around = layout.empty? ? "" : find_view(["layouts/#{layout}"], format)
        Views.render_mailer_view(file, view_assigns, around, self)
      end

      # A text for a part of {#mail}'s block: `render plain: "..."`, `render
      # html: "..."`, a view (`render "welcome"`, `render template:
      # "shared/notice"`) or, without either, the action's own, in the class's
      # layout or `layout:`'s (`false` for none).
      # @param view [String, Symbol, nil]
      # @param options [Hash]
      # @return [String]
      # @raise [Cybertrain::Template::MissingTemplate]
      # @api public
      def render(view = nil, options = {})
        return render_named(view.to_s, options) unless view.is_a?(Hash)

        render_named("", view)
      end

      def render_named(view, options)
        options.each_key do |key|
          next if %w[plain html template layout].include?(key.to_s)

          message = "render takes no #{key}: in a mailer (plain:, html:, template: and layout:)"
          raise ArgumentError, message
        end
        @mail_rendered = true
        return options[:plain].to_s unless options[:plain].nil?
        return options[:html].to_s unless options[:html].nil?

        name = options[:template].to_s
        name = view if name.empty?
        name = @mailer_action if name.empty?
        name = "#{mailer_path}/#{name}" unless name.include?("/")
        file = find_view([name], @mail_format)
        raise Template::MissingTemplate, missing_view("#{name}.#{@mail_format}.erb") if file.empty?

        layout = mailer_layout
        layout = options[:layout] == false ? "" : options[:layout].to_s unless options[:layout].nil?
        render_view(file, @mail_format, layout)
      end

      # The format {#render} looks for: the part {MailFormats} is at.
      def mail_format=(format)
        @mail_format = format
      end

      # Whether `content_type:` makes `body:` the HTML part.
      def self.html_body?(type)
        kind = type.split(";").first.to_s.strip.downcase
        return kind == "text/html" if kind.empty? || kind == "text/html" || kind == "text/plain"

        message = "mail takes content_type: \"text/html\" or \"text/plain\" (got #{type.inspect})"
        raise ArgumentError, message
      end

      # `"Ada Lovelace <ada@example.com>"` (Mailer.email_address_with_name),
      # as Rails' mailer helper.
      # @return [String]
      # @api public
      def email_address_with_name(address, name)
        Mailer.email_address_with_name(address, name)
      end

      # The subject of a mail that names none: the dictionary's
      # `<mailer>.<action>.subject` (the mailer's view path with dots:
      # "admin.notice_mailer.created.subject") with these values in it, else
      # the action's name humanized ("Password reset").
      # @example
      #   mail(to: @user.email_address, subject: default_i18n_subject(name: @user.name))
      # @param values [Hash]
      # @return [String]
      # @api public
      def default_i18n_subject(values = {})
        words = @mailer_action.tr("_", " ")
        given = { default: nil }
        given[:default] = words.empty? ? "" : "#{words[0, 1].to_s.upcase}#{words[1, words.size - 1]}"
        values.each { |name, value| given[name] = value }
        I18n.t("#{mailer_path.tr("/", ".")}.#{@mailer_action}.subject", given).to_s
      end

      # Before the action runs (the generated class methods): its params
      # and name.
      # @return [nil]
      def mailer_setup(params, action)
        @params = params
        @mailer_action = action.to_s
        nil
      end

      # After the action: the message, a skipped one ({MailMessage.skipped})
      # when {#mail} was not called.
      # @return [MailMessage]
      def mailer_result
        return MailMessage.skipped(mailer_class_name, @mailer_action) unless @mail_called

        @mail_message.mark_origin(mailer_class_name, @mailer_action)
        @mail_message
      end

      # After a before callback: whether it rendered the mail, which ends the
      # action. As in Rails, a mail whose text is `body:` does not.
      # @return [Boolean]
      def mail_halts?
        @mail_halted = @mail_rendered
      end

      # @return [Boolean]
      def mail_halted?
        @mail_halted
      end

      # Gives an action's error, else the one that caused it, to the class's
      # `rescue_from`s, or raises it again.
      # @return [nil]
      def rescue_mail(error)
        each = error
        until each.nil?
          return nil if mail_rescued?(each)

          each = each.cause
        end
        raise error
      end

      # The generated half overrides these (gen/mailers.rb).

      # @return [String] "UserMailer"
      def mailer_class_name
        ""
      end

      # @return [String] the view directory, "user_mailer"
      def mailer_path
        ""
      end

      # @return [String] the layout's name, "" for none
      def mailer_layout
        ""
      end

      # @return [Array<String>] the directories of app/views that the views
      #   are in, each with its "/" ("" for app/views), as
      #   `append_view_path` gives them
      def mailer_view_dirs
        [""]
      end

      # @return [Array<String>] the names `default` has a value for
      def mailer_default_names
        Array.new(0) { "" }
      end

      # @return [String, nil] the value, as {#mail} would be given it
      def mailer_default(name)
        nil
      end

      # Runs an action, inside its callbacks, with the arguments of the list.
      # @api private
      def mailer_process(action, job_list)
        message = "#{mailer_class_name} has no action #{action}"
        raise ArgumentError, message
      end

      # Runs the block, which delivers the mail, inside the class's
      # `before_deliver` and its like.
      # @api private
      def deliver_callbacks
        yield
        nil
      end

      # Runs the `rescue_from` that takes the error, if one does.
      # @return [Boolean]
      def mail_rescued?(error)
        false
      end

      # What the views read: the action's instance variables by name.
      # @return [Hash{String => Object}]
      def view_assigns
        Cast.empty_hash
      end
    end
  end
end
