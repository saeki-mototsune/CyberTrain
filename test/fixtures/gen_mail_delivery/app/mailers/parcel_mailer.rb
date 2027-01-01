# The callbacks of a delivery, and actions with every kind of parameter.
class ParcelMailer < ApplicationMailer
  before_deliver :check_recipient, if: -> { params[:closed] }
  before_deliver { ParcelTrail.note("before #{message.subject}") }
  around_deliver :measure, unless: :quiet?
  after_deliver :late, if: -> { params[:late] }

  def sent(code, unit = "JPY", *notes, at: Time.utc(2027, 1, 2), **options)
    ParcelTrail.note("runs")
    mail(to: ["Ada <ada@example.com>", "bob@example.com"], cc: "carl@example.com", reply_to: "desk@example.com",
         subject: "Parcel #{code.inspect}", "X-Parcel" => "p1",
         body: "#{unit} #{notes.inspect} #{at.year}-#{at.month}-#{at.day} #{options[:kind].inspect}\n")
  end

  def both
    attachments["terms.txt"] = "Terms" if params[:terms]
    mail(to: "ada@example.com", subject: "Both")
  end

  def html_only
    mail(to: "ada@example.com", subject: "Html", body: "<b>h</b>", content_type: "text/html")
  end

  def spoken = mail(to: "ada@example.com", subject: I18n.locale.to_s, body: "x")

  def nobody = ParcelTrail.note("nobody")

  def broken = raise(KeyError, "broken")

  def raw = raise(IOError, "raw")

  def held
    mail(to: "ada@example.com", subject: "Held", body: "held")
    message.perform_deliveries = false
  end

  def thread
    headers["References"] = "<a@example.com> <b@example.com>"
    headers["In-Reply-To"] = "<b@example.com>"
    headers["Message-ID"] = "<c@example.com>"
    mail(to: "ada@example.com", subject: "Thread", body: "x")
  end

  private

  def check_recipient
    ParcelTrail.note("closed")
    throw :abort
  end

  def measure
    ParcelTrail.note("in")
    yield
    ParcelTrail.note("out")
  end

  def quiet? = params[:quiet]

  def late = raise(KeyError, "late")
end
