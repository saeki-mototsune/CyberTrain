# Mailer previews, as Rails' ActionMailer::Preview (docs/design.md D156):
# classes in test/mailers/previews whose methods answer a mail,
# shown in development at /cybertrain/mailers. gen writes the
# registrations at the end of gen/mailers.rb (Spinel cannot list a
# class's methods at run time); the page is the MailerPreviewFeature's
# middleware, mounted only in development.
require "cybertrain/feature"
require "cybertrain/middleware"
require "cybertrain/html"

module Cybertrain
  # The superclass of a preview class:
  #
  #     # test/mailers/previews/user_mailer_preview.rb
  #     class UserMailerPreview < ActionMailer::Preview
  #       def welcome
  #         UserMailer.welcome(User.first)
  #       end
  #     end
  #
  # @api public
  class MailerPreview
  end

  # The registered previews and their page.
  # @api private
  module MailerPreviews
    PATH = "/cybertrain/mailers"

    @mailers = Array.new(0) { "" }
    @actions = Array.new(0) { "" }
    @builders = Array.new(0) { -> { MailMessage.new(to: "", subject: "", body: "") } }

    # One preview: `mailer` ("user_mailer"), `action` ("welcome") and the
    # block that builds its message (gen/mailers.rb calls this).
    # The first registration registers MailerPreviewFeature, so a program
    # without previews has no hook (test/features_mailer.rb).
    def self.register(mailer, action, &builder)
      Features.register_feature(MailerPreviewFeature.new) if @mailers.empty?
      @mailers << mailer
      @actions << action
      @builders << builder
      nil
    end

    def self.count = @mailers.size

    # The index of a preview, -1 for none.
    def self.find(mailer, action)
      i = 0
      while i < @mailers.size
        return i if @mailers[i] == mailer && @actions[i] == action

        i += 1
      end
      -1
    end

    # The list page.
    def self.index_html
      out = +"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>Mailer previews</title></head><body>"
      out << "<h1>Mailer previews</h1>"
      last = ""
      i = 0
      while i < @mailers.size
        mailer = @mailers[i]
        unless mailer == last
          out << "</ul>" unless last.empty?
          out << "<h2>" << Html.escape(mailer) << "</h2><ul>"
          last = mailer
        end
        href = "#{PATH}/#{mailer}/#{@actions[i]}"
        out << "<li><a href=\"" << Html.escape(href) << "\">" << Html.escape(@actions[i]) << "</a></li>"
        i += 1
      end
      out << "</ul>" unless last.empty?
      out << "</body></html>"
      out
    end

    # The page of one preview: its headers, the HTML part in an iframe,
    # the text part and the attachments' names.
    def self.message_html(mailer, action, message)
      out = +"<!DOCTYPE html><html><head><meta charset=\"utf-8\"><title>"
      out << Html.escape("#{mailer}##{action}") << "</title></head><body>"
      out << "<p><a href=\"" << PATH << "\">All previews</a></p><table>"
      [["From", message.mail_from], ["To", message.mail_to], ["Cc", message.mail_cc],
       ["Bcc", message.mail_bcc], ["Reply-To", message.mail_reply_to],
       ["Subject", message.mail_subject]].each { |pair| out << header_row(pair[0], pair[1]) }
      message.mail_headers.each { |name, text| out << header_row(name, text) }
      names = Array.new(0) { "" }
      message.mail_attachments.each { |a| names << a.attachment_filename }
      out << "<tr><th>Attachments</th><td>" << Html.escape(names.join(", ")) << "</td></tr>" unless names.empty?
      out << "</table>"
      unless message.mail_html.empty?
        src = "#{PATH}/#{mailer}/#{action}?part=html"
        out << "<iframe style=\"width:100%;height:60vh;border:1px solid #ccc\" src=\"" << Html.escape(src) << "\"></iframe>"
      end
      unless message.mail_body.empty?
        out << "<h2>Text</h2><pre>" << Html.escape(message.mail_body) << "</pre>"
      end
      out << "</body></html>"
      out
    end

    def self.header_row(name, text)
      return "" if text.empty?

      "<tr><th>#{Html.escape(name)}</th><td>#{Html.escape(text)}</td></tr>"
    end

    # Answers a GET under PATH: true when it was one of the pages.
    def self.serve(ctx)
      request = ctx.request
      path = request.path
      response = ctx.response
      response.content_type = "text/html; charset=utf-8"
      if path == PATH || path == "#{PATH}/"
        response.status = 200
        response.body = MailerPreviews.index_html
        return true
      end
      rest = path[PATH.size + 1, path.size - PATH.size - 1].to_s
      slash = rest.index("/")
      return false if slash.nil?

      mailer = rest[0, slash].to_s
      action = rest[slash + 1, rest.size - slash - 1].to_s
      i = MailerPreviews.find(mailer, action)
      return false if i < 0

      message = @builders[i].call.message
      response.status = 200
      response.body = if request.query_value("part") == "html"
                        message.mail_html
                      else
                        MailerPreviews.message_html(mailer, action, message)
                      end
      true
    end
  end

  # GET /cybertrain/mailers and below, in development.
  # @api private
  class MailerPreviewEndpoint < Middleware
    def call(ctx)
      request = ctx.request
      path = request.path
      under = path == MailerPreviews::PATH || path.start_with?("#{MailerPreviews::PATH}/")
      return super unless under && (request.get? || request.head?)
      return nil if MailerPreviews.serve(ctx)

      super
    end
  end

  # The previews' page (D156): mounted in development while a preview is
  # registered.
  # @api private
  class MailerPreviewFeature < Feature
    def feature_name
      "mailer_previews"
    end

    def feature_rank
      35
    end

    def feature_middleware(app, config)
      return nil unless config.development? && MailerPreviews.count > 0

      MailerPreviewEndpoint.new(app)
    end
  end
end

# Rails' namespace of the mailers.
# @api public
module ActionMailer
  # Rails' name of {Cybertrain::MailerPreview}, a class of its own to inherit
  # from.
  # @api public
  class Preview < Cybertrain::MailerPreview
  end
end
