# Cybertrain::Test::SmtpReceiver, several messages on one connection
# (docs/design.md D203): each MAIL begins a ReceivedMessage of its own. The
# framework's Mailer sends one message per connection, so the sessions here
# are played on a raw socket, one command at a time as an SMTP client does.
# Every wait is bounded; ports and timings are never printed.
require "socket"
require "cybertrain/mailer"
require "cybertrain/test"
require "cybertrain/test/smtp_receiver"

# What arrives within 5 seconds, "" once the receiver has closed.
def smtp_read(sock)
  return "" if sock.wait_readable(5).nil?

  sock.readpartial(16_384)
rescue EOFError
  ""
end

# Sends one command (or a whole message) and answers the reply's code. The
# receiver writes a reply whole, so its end is the last line's CRLF.
def smtp_say(sock, text)
  sock.write(text + "\r\n") unless text.empty?
  got = String.new
  until got.end_with?("\r\n")
    chunk = smtp_read(sock)
    break if chunk.empty?

    got << chunk
  end
  got.byteslice(0, 3)
end

# A connection past its greeting and EHLO.
def smtp_open(port)
  sock = TCPSocket.new("127.0.0.1", port)
  assert_equal "220", smtp_say(sock, "")
  assert_equal "250", smtp_say(sock, "EHLO client.test")
  sock
end

# MAIL, RCPT, DATA and a message with `subject`: the codes of the replies,
# stopping at the first that refuses.
def smtp_send(sock, from, to, subject)
  codes = Array.new(0) { "" }
  codes << smtp_say(sock, "MAIL FROM:<#{from}>")
  return codes.join(" ") unless codes[0] == "250"

  codes << smtp_say(sock, "RCPT TO:<#{to}>")
  return codes.join(" ") unless codes[1] == "250"

  codes << smtp_say(sock, "DATA")
  return codes.join(" ") unless codes[2] == "354"

  codes << smtp_say(sock, "Subject: #{subject}\r\n\r\nbody of #{subject}\r\n.")
  codes.join(" ")
end

ACCEPTED = "250 250 354 250"

test "each message of a connection is a ReceivedMessage with its own envelope, data and transcript" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = smtp_open(smtp.start)
  assert_equal ACCEPTED, smtp_send(sock, "a@example.com", "one@example.org", "First")
  assert_equal ACCEPTED, smtp_send(sock, "b@example.com", "two@example.org", "Second")
  assert_equal ACCEPTED, smtp_send(sock, "c@example.com", "three@example.org", "Third")
  # Recorded when the connection ends, all at once.
  assert_equal 0, smtp.received_count
  assert_equal "221", smtp_say(sock, "QUIT")
  mails = smtp.received_messages(3)
  sock.close
  smtp.stop
  assert_equal 3, mails.size
  assert_equal ["First", "Second", "Third"], mails.map { |m| m.message_header("Subject") }
  assert_equal ["a@example.com", "b@example.com", "c@example.com"], mails.map { |m| m.envelope_from }
  assert_equal ["one@example.org"], mails[0].envelope_recipients
  assert_equal ["three@example.org"], mails[2].envelope_recipients
  assert_equal "body of Second\r\n", mails[1].message_body
  assert_equal ["EHLO client.test", "MAIL FROM:<a@example.com>", "RCPT TO:<one@example.org>", "DATA"],
               mails[0].transcript
  assert_equal ["MAIL FROM:<b@example.com>", "RCPT TO:<two@example.org>", "DATA"], mails[1].transcript
  assert_equal ["MAIL FROM:<c@example.com>", "RCPT TO:<three@example.org>", "DATA", "QUIT"], mails[2].transcript
  assert_equal "First", smtp.received_message.message_header("Subject")
end

test "max counts connections: received_messages waits for them to end and answers every message" do
  smtp = Cybertrain::Test::SmtpReceiver.new(max: 2)
  port = smtp.start
  sock = smtp_open(port)
  smtp_send(sock, "a@example.com", "one@example.org", "First")
  smtp_send(sock, "a@example.com", "two@example.org", "Second")
  smtp_say(sock, "QUIT")
  sock.close
  assert_equal 2, smtp.received_messages(2).size
  # Two messages have come, on one connection of two: the default count
  # still waits for the other (here until its time runs out).
  assert_equal 2, smtp.received_messages(0, 0.2).size
  assert smtp.serving?
  mailer = Cybertrain::Mailer.new(host: "127.0.0.1", port: port, tls: "none", from: "app@example.com", timeout: 2,
                                  deadline: 5)
  mailer.deliver(to: "three@example.org", subject: "Third", body: "x")
  mails = smtp.received_messages
  smtp.stop
  assert_equal ["First", "Second", "Third"], mails.map { |m| m.message_header("Subject") }
  assert_equal "QUIT", mails[2].transcript.last
end

test "RSET between messages keeps the envelope of the message before it" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = smtp_open(smtp.start)
  assert_equal ACCEPTED, smtp_send(sock, "a@example.com", "one@example.org", "First")
  assert_equal "250", smtp_say(sock, "RSET")
  assert_equal ACCEPTED, smtp_send(sock, "b@example.com", "two@example.org", "Second")
  assert_equal "250", smtp_say(sock, "RSET")
  assert_equal "221", smtp_say(sock, "QUIT")
  mails = smtp.received_messages(2)
  sock.close
  smtp.stop
  assert_equal 2, mails.size
  assert_equal "a@example.com", mails[0].envelope_from
  assert_equal ["one@example.org"], mails[0].envelope_recipients
  assert_equal "RSET", mails[0].transcript.last
  assert_equal "b@example.com", mails[1].envelope_from
  assert_equal ["RSET", "QUIT"], mails[1].transcript.last(2)
end

test "a message abandoned with RSET, or by a second MAIL, is one that was not delivered" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = smtp_open(smtp.start)
  assert_equal "250", smtp_say(sock, "MAIL FROM:<gone@example.com>")
  assert_equal "250", smtp_say(sock, "RCPT TO:<one@example.org>")
  assert_equal "250", smtp_say(sock, "RSET")
  assert_equal "250", smtp_say(sock, "MAIL FROM:<again@example.com>")
  assert_equal ACCEPTED, smtp_send(sock, "a@example.com", "two@example.org", "Sent")
  smtp_say(sock, "QUIT")
  mails = smtp.received_messages(3)
  sock.close
  smtp.stop
  assert_equal [false, false, true], mails.map { |m| m.delivered? }
  assert_equal ["gone@example.com", "again@example.com", "a@example.com"], mails.map { |m| m.envelope_from }
  assert_equal ["one@example.org"], mails[0].envelope_recipients
  assert_equal 0, mails[1].envelope_recipients.size
  assert_equal ["two@example.org"], mails[2].envelope_recipients
end

test "a refused delivery is a message of its own, whatever step refused it" do
  step_codes = { mail: "550", rcpt: "250 550", data: "250 250 550", message: "250 250 354 550" }
  step_codes.each_key do |step|
    smtp = Cybertrain::Test::SmtpReceiver.new(reject: { step => "550 5.7.1 no" })
    sock = smtp_open(smtp.start)
    assert_equal step_codes[step], smtp_send(sock, "a@example.com", "one@example.org", "First")
    assert_equal step_codes[step], smtp_send(sock, "b@example.com", "two@example.org", "Second")
    smtp_say(sock, "QUIT")
    mails = smtp.received_messages(2)
    sock.close
    smtp.stop
    assert_equal 2, mails.size
    assert_equal [false, false], mails.map { |m| m.delivered? }
    assert_equal "MAIL FROM:<a@example.com>", mails[0].transcript[1]
    assert_equal "MAIL FROM:<b@example.com>", mails[1].transcript[0]
  end
end

test "RCPT and DATA without a MAIL are refused and leave the message before them alone" do
  smtp = Cybertrain::Test::SmtpReceiver.new
  sock = smtp_open(smtp.start)
  assert_equal "503", smtp_say(sock, "RCPT TO:<early@example.org>")
  assert_equal ACCEPTED, smtp_send(sock, "a@example.com", "one@example.org", "First")
  assert_equal "503", smtp_say(sock, "RCPT TO:<late@example.org>")
  assert_equal "503", smtp_say(sock, "DATA")
  smtp_say(sock, "QUIT")
  mails = smtp.received_messages
  sock.close
  smtp.stop
  assert_equal 1, mails.size
  assert_equal ["one@example.org"], mails[0].envelope_recipients
  assert_equal "First", mails[0].message_header("Subject")
end

test "a disconnect between messages adds nothing; one inside a message leaves it undelivered" do
  between = Cybertrain::Test::SmtpReceiver.new
  sock = smtp_open(between.start)
  smtp_send(sock, "a@example.com", "one@example.org", "First")
  smtp_send(sock, "a@example.com", "two@example.org", "Second")
  sock.close
  mails = between.received_messages
  between.stop
  assert_equal [true, true], mails.map { |m| m.delivered? }
  assert_equal "DATA", mails[1].transcript.last

  inside = Cybertrain::Test::SmtpReceiver.new
  sock2 = smtp_open(inside.start)
  smtp_send(sock2, "a@example.com", "one@example.org", "First")
  smtp_say(sock2, "MAIL FROM:<b@example.com>")
  smtp_say(sock2, "RCPT TO:<two@example.org>")
  smtp_say(sock2, "DATA")
  sock2.write("Subject: cut\r\n\r\nhal")
  sock2.close
  cut = inside.received_messages
  inside.stop
  assert_equal [true, false], cut.map { |m| m.delivered? }
  assert_equal "b@example.com", cut[1].envelope_from
  assert_equal "", cut[1].message_data
end

test "a client that goes silent, and stop, end the connection with its messages recorded" do
  silent = Cybertrain::Test::SmtpReceiver.new(read_timeout: 0.5)
  sock = smtp_open(silent.start)
  smtp_send(sock, "a@example.com", "one@example.org", "First")
  smtp_send(sock, "a@example.com", "two@example.org", "Second")
  assert_equal 2, silent.received_messages.size
  sock.close
  silent.stop

  held = Cybertrain::Test::SmtpReceiver.new(read_timeout: 30.0)
  sock2 = smtp_open(held.start)
  smtp_send(sock2, "a@example.com", "one@example.org", "First")
  smtp_send(sock2, "a@example.com", "two@example.org", "Second")
  held.stop
  assert_equal 2, held.received_messages(2, 0.1).size
  sock2.close
end

Cybertrain::Test.run!
