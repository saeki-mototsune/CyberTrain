# Callbacks with conditions, blocks, a block of parts, threads.
class OrderMailer < ApplicationMailer
  skip_before_action :note_start, only: :thread
  before_action :set_order, except: %i[thread]
  before_action(only: :held) { mail(to: "desk@example.com", subject: "Held", body: "held") }
  before_action(only: :closed) { mail(to: "desk@example.com", subject: "Closed", template_name: "created") }
  around_action :trail, if: -> { @order.to_i > 1 }
  after_action { message.mail_subject = "[shop] #{message.mail_subject}" }
  rescue_from(KeyError) { |error| MailTrail.note("no #{error.message}") }
  layout -> { action_name == "parts" ? "plain" : "mailer" }

  helper_method def total(unit = "JPY")
    "#{@order * 100} #{unit}"
  end

  def created
    mail(to: ["ada@example.com", nil, "bob@example.com"], cc: [], from: "orders@example.com", "X-Shop" => "orders")
  end

  def held
    MailTrail.note("runs")
  end

  def closed
    MailTrail.note("never")
  end

  def parts
    mail to: "ada@example.com", subject: "Parts" do |format|
      format.html { render "created" }
      format.text { render plain: "Order #{@order}" }
    end
  end

  def one_part
    mail(to: "ada@example.com", template_name: "created") { |format| format.html }
  end

  def html_body
    mail(to: "ada@example.com", subject: "B", body: "<b>#{@order}</b>", content_type: "text/html")
  end

  def broken
    raise ArgumentError, "no order" if @order == 1

    mail(to: "ada@example.com", subject: "a\r\nBcc: x@example.com", body: "x")
  rescue IOError
    raise KeyError, "never"
  end

  def missing = raise(KeyError, "order")

  def thread(ids)
    headers "Message-ID" => "c3@shop.example", "References" => ids
    headers[:in_reply_to] = ids.last
    mail(to: "ada@example.com", subject: "Re: order", body: "ok", date: Time.utc(2027, 1, 1, 9))
  end

  private

  def set_order
    @order = params[:order] || 1
  end

  def trail
    MailTrail.note("in")
    yield
  ensure
    MailTrail.note("out")
  end
end
