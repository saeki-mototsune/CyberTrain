# The article index, the article page and what they render (layout, sign-in
# links, comment component, comment form), written by hand as Ruby with typed
# arguments (docs/design.md D225): the floor a compiled template could reach
# if every value's type were known. No environment, no argument lists, no
# FormBuilder, no SafeString; paths are interpolations. Text still comes from
# the dictionary (I18n), and the asset, CSRF, CSP and stream tags from the
# framework's own helpers, as any backend would take them.
# Other pages render through the interpreter.
require_relative "hook"

class ApplicationHelpers < Cybertrain::Template::Helpers
  STYLESHEET = Array.new(0) { [nil, 0, 0.0, "", true][0] }
  STYLESHEET << "application"
  NO_OPTIONS = Cybertrain::Cast.empty_hash

  # A String that holds nothing to escape is answered as it is.
  def hand_escape(text)
    n = text.bytesize
    i = 0
    while i < n
      b = text.getbyte(i)
      return Cybertrain::Html.escape(text) if b == 38 || b == 60 || b == 62 || b == 34 || b == 39
      i += 1
    end
    text
  end

  def hand_token = hand_escape(session_csrf_token)

  def hand_t(key) = hand_escape(I18n.t(key))

  def hand_layout(content, lang, path_en, path_ja, email, notice, alert, token)
    out = String.new
    out << "<!DOCTYPE html>\n<html lang=\"" << hand_escape(lang) << "\">\n  <head>\n    <title>"
    out << hand_t("layouts.application.title")
    out << "</title>\n    <meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n    "
    out << csrf_meta_tags.to_s << "\n    " << csp_meta_tag.to_s << "\n    "
    out << stylesheet_link_tag(STYLESHEET, NO_OPTIONS).to_s << "\n    "
    out << javascript_importmap_tags("application").to_s
    out << "\n  </head>\n  <body>\n    <header class=\"brand\"><a href=\"/\">" << hand_t("layouts.application.brand")
    out << "</a></header>\n    <nav class=\"locale\">\n      <a href=\"" << hand_escape(path_en) << "\">"
    out << hand_t("layouts.application.english") << "</a> |\n      <a href=\"" << hand_escape(path_ja) << "\">"
    out << hand_t("layouts.application.japanese") << "</a>\n    </nav>\n    <main>\n      <nav class=\"session\">\n"
    if email.empty?
      out << "    <a href=\"/session/new\">" << hand_t("sessions.nav.sign_in") << "</a>\n"
    else
      out << "    <span>" << hand_escape(email) << "</span>\n    <a href=\"/account/edit\">"
      out << hand_t("sessions.nav.account") << "</a>\n    "
      out << hand_delete_button("/session", hand_t("sessions.nav.sign_out"), token) << "\n"
    end
    out << "</nav>\n\n"
    out << "        <p class=\"notice\">" << hand_escape(notice) << "</p>\n" unless notice.empty?
    out << "        <p class=\"alert\">" << hand_escape(alert) << "</p>\n" unless alert.empty?
    out << "      " << content << "\n    </main>\n  </body>\n</html>\n"
    out
  end

  def hand_delete_button(path, text, token)
    "<form class=\"button_to\" method=\"post\" action=\"#{path}\"><input type=\"hidden\" name=\"_method\" value=\"delete\"><input type=\"hidden\" name=\"authenticity_token\" value=\"#{token}\"><button type=\"submit\">#{text}</button></form>"
  end

  def hand_date_field(name, value)
    return "<input type=\"date\" name=\"#{name}\" id=\"#{name}\">" if value.empty?

    "<input type=\"date\" name=\"#{name}\" id=\"#{name}\" value=\"#{hand_escape(value)}\">"
  end

  def hand_index(articles, count, from, to, order)
    out = String.new
    out << "<h1>" << hand_t("articles.index.title") << "</h1>\n\n<p class=\"article-count\">"
    number = Cybertrain::NumberHelper.number_with_delimiter(count)
    out << hand_escape(I18n.t("articles.index.count", count: count, number: number))
    out << "</p>\n\n<form action=\"/articles\" method=\"get\">\n  <label for=\"from\">" << hand_t("articles.index.from")
    out << "</label>\n  " << hand_date_field("from", from) << "\n  <label for=\"to\">" << hand_t("articles.index.to")
    out << "</label>\n  " << hand_date_field("to", to) << "\n  <label for=\"order\">" << hand_t("articles.index.order")
    out << "</label>\n  <select name=\"order\" id=\"order\"><option"
    out << " selected=\"selected\"" if order == "new"
    out << " value=\"new\">" << hand_t("articles.index.newest_first") << "</option>\n<option"
    out << " selected=\"selected\"" if order == "old"
    out << " value=\"old\">" << hand_t("articles.index.oldest_first") << "</option></select>\n"
    out << "  <input type=\"submit\" name=\"commit\" value=\"" << hand_t("articles.index.filter") << "\">\n</form>\n"
    out << "<table>\n  <thead>\n    <tr>\n      <th>" << hand_t("articles.index.article_title") << "</th>\n      <th>"
    out << hand_t("articles.index.body") << "</th>\n      <th>" << hand_t("articles.index.comments")
    out << "</th>\n      <th></th>\n    </tr>\n  </thead>\n  <tbody>\n"
    i = 0
    while i < articles.size
      article = articles[i]
      out << "      <tr>\n        <td>" << hand_escape(article.title.to_s) << "</td>\n        <td>"
      out << hand_escape(article.body.to_s) << "</td>\n        <td class=\"comment-count\">"
      out << Cybertrain::NumberHelper.number_with_delimiter(article.comments.to_a.size)
      out << "</td>\n        <td><a href=\"/articles/#{article.id}\">" << hand_t("articles.index.show")
      out << "</a></td>\n      </tr>\n"
      i += 1
    end
    out << "  </tbody>\n</table>\n\n<p><a href=\"/articles/new\">" << hand_t("articles.index.new_article") << "</a></p>\n"
    out
  end

  def hand_show(article, admin, token)
    id = article.id
    out = String.new
    out << "<h1>" << hand_escape(article.title.to_s) << "</h1>\n"
    if article.cover_attached?
      out << "<p><img src=\"" << hand_escape(article.cover_url) << "\" alt=\"" << hand_escape(article.cover_filename) << "\"></p>"
    end
    out << "\n\n<p>" << hand_escape(article.body.to_s) << "</p>\n\n<p class=\"dates\">" << hand_t("articles.show.written")
    at = article.created_at
    out << " <time datetime=\"" << at.utc.strftime("%Y-%m-%dT%H:%M:%SZ") << "\">" unless at.nil?
    out << hand_escape(I18n.l(at, format: :long)) << "</time>" unless at.nil?
    out << "</p>\n\n<p>\n  <a href=\"/articles/#{id}/edit\">" << hand_t("articles.show.edit")
    out << "</a> |\n  <a href=\"/articles\">" << hand_t("articles.show.back") << "</a>\n</p>\n\n"
    out << hand_delete_button("/articles/#{id}", hand_t("articles.show.destroy"), token) << "\n\n"
    out << "  <p><a href=\"/admin/articles\">" << hand_t("articles.show.manage") << "</a></p>\n" if admin
    out << "\n<h2>" << hand_t("articles.show.comments") << "</h2>\n\n"
    stream = Array.new(0) { [nil, 0, 0.0, "", true][0] }
    stream << article
    out << helper_call("turbo_stream_from", stream, NO_OPTIONS, nil, nil, NO_OPTIONS).to_s
    out << "\n\n<div id=\"comments\">\n"
    comments = article.comments.to_a
    i = 0
    while i < comments.size
      out << "    " << hand_comment(comments[i], token) << "\n"
      i += 1
    end
    out << "</div>\n\n<h2>" << hand_t("articles.show.add_comment") << "</h2>\n\n<div id=\"comment_form\">\n  "
    out << hand_comment_form(id, token) << "\n</div>\n"
    out
  end

  def hand_comment(comment, token)
    author = "<strong class=\"comment-author\">#{hand_escape(comment.commenter.to_s)}</strong>"
    out = String.new
    out << "<div class=\"comment\" id=\"comment_#{comment.id}\">\n  <p>"
    out << I18n.t("comment_component.wrote_html", author: author) << "</p>\n\n  <p>" << hand_escape(comment.body.to_s)
    out << "</p>\n\n  "
    out << hand_delete_button("/articles/#{comment.article_id}/comments/#{comment.id}", hand_t("comment_component.destroy"), token)
    out << "\n</div>\n"
    out
  end

  # The form for a new comment without errors (what the article page shows).
  def hand_comment_form(article_id, token)
    out = String.new
    out << "<form action=\"/articles/#{article_id}/comments\" method=\"post\"><input type=\"hidden\" name=\"authenticity_token\" value=\"#{token}\">"
    out << "\n  <div class=\"field\">\n    <label for=\"comment_commenter\">" << hand_escape(I18n.human_attribute_name("comment", "commenter"))
    out << "</label>\n    <input type=\"text\" name=\"comment[commenter]\" id=\"comment_commenter\">\n  </div>\n\n"
    out << "  <div class=\"field\">\n    <label for=\"comment_body\">" << hand_escape(I18n.human_attribute_name("comment", "body"))
    out << "</label>\n    <textarea name=\"comment[body]\" id=\"comment_body\">\n</textarea>\n  </div>\n\n"
    out << "  <div class=\"actions\">\n    <input type=\"submit\" name=\"commit\" value=\""
    out << hand_escape(I18n.t("helpers.submit.create", model: I18n.human_model_name("comment")))
    out << "\">\n  </div>\n</form>"
    out
  end
end

class ArticlesController
  def page_text(name, locals, layout, format)
    return super unless format == :html && (name == "index" || name == "show")

    helpers = ApplicationHelpers.new(self)
    token = helpers.hand_token
    content = if name == "index"
                helpers.hand_index(@articles, @article_count, @from.to_s, @to.to_s, @order)
              else
                helpers.hand_show(@article, admin?, token)
              end
    user = @current_user
    email = user.nil? ? "" : user.email_address.to_s
    helpers.hand_layout(content, html_lang, path_in_locale("en"), path_in_locale("ja"), email,
                        flash[:notice].to_s, flash[:alert].to_s, token)
  end
end
