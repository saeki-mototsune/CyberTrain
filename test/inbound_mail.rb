require "base64"
require "cybertrain/test"
require "cybertrain/inbound_mail"

# Cybertrain::InboundMail (docs/design.md D169): received messages parsed
# as Rails' mail gem reads them for Action Mailbox.

PLAIN = "From: \"Ann Example\" <ann@example.com>\r\n" \
        "To: support@example.com, \"Bob, Jr.\" <bob@example.org>\r\n" \
        "Cc: Team: carol@example.net, dave@example.net;\r\n" \
        "Subject: =?UTF-8?B?5rOo5paH?= =?UTF-8?Q?_=E3=81=AB=E3=81=A4=E3=81=84=E3=81=A6?=\r\n" \
        " (folded)\r\n" \
        "Message-ID: <abc.123@example.com>\r\n" \
        "In-Reply-To: <prev@example.com>\r\n" \
        "Date: Sat, 19 Dec 2026 10:00:00 +0900\r\n" \
        "X-Original-To: help@example.com\r\n" \
        "\r\n" \
        "Hello,\r\nsecond line\r\n"

MULTI = <<~MAIL.b.gsub("\n", "\r\n")
  From: ann@example.com
  To: support@example.com
  Subject: Report
  MIME-Version: 1.0
  Content-Type: multipart/mixed; boundary="outer"

  preamble, ignored
  --outer
  Content-Type: multipart/alternative; boundary=inner

  --inner
  Content-Type: text/plain; charset=utf-8
  Content-Transfer-Encoding: quoted-printable

  Caf=C3=A9 au lait, a long line that is softly =
  broken.
  --inner
  Content-Type: text/html; charset="iso-8859-1"

  <p>Caf\xE9</p>
  --inner--
  --outer
  Content-Type: application/pdf; name="r.pdf"
  Content-Disposition: attachment; filename*=UTF-8''%E5%A0%B1%E5%91%8A.pdf
  Content-Transfer-Encoding: base64

  #{Base64.strict_encode64("%PDF-1.4 bytes")}
  --outer
  Content-Type: image/png
  Content-Disposition: inline; filename="logo.png"
  Content-Transfer-Encoding: base64

  #{Base64.strict_encode64("\x89PNG".b)}
  --outer--
  epilogue
MAIL

test "addresses, subject words, ids and recipients" do
  mail = Cybertrain::InboundMail.parse(PLAIN)
  assert_equal ["ann@example.com"], mail.from
  assert_equal ["support@example.com", "bob@example.org"], mail.to
  assert_equal ["carol@example.net", "dave@example.net"], mail.cc
  assert_equal "注文 について (folded)", mail.subject
  assert_equal "abc.123@example.com", mail.message_id
  assert_equal "prev@example.com", mail.in_reply_to
  assert_equal "Sat, 19 Dec 2026 10:00:00 +0900", mail.date
  assert_equal ["support@example.com", "bob@example.org", "carol@example.net", "dave@example.net", "help@example.com"],
               mail.recipients
  refute mail.multipart?
  assert_equal "text/plain", mail.mime_type
  assert_equal "Hello,\r\nsecond line\r\n", mail.decoded
  assert_equal 0, mail.attachments.size
end

test "a multipart message: text, html, attachments, encodings" do
  mail = Cybertrain::InboundMail.parse(MULTI)
  assert mail.multipart?
  assert_equal "multipart/mixed", mail.mime_type
  assert_equal "Café au lait, a long line that is softly broken.", mail.text_part.decoded
  assert_equal "<p>Café</p>", mail.html_part.decoded
  assert_equal mail.text_part.decoded, mail.decoded
  files = mail.attachments
  assert_equal 2, files.size
  assert_equal "報告.pdf", files[0].filename
  assert_equal "application/pdf", files[0].mime_type
  assert_equal "%PDF-1.4 bytes", files[0].decoded
  assert_equal "logo.png", files[1].filename
  assert_equal "\x89PNG".b, files[1].decoded
end

test "LF line ends, a missing Content-Type, and a header-only message" do
  mail = Cybertrain::InboundMail.parse("From: a@b.c\nSubject: plain\n\nbody\n")
  assert_equal "plain", mail.subject
  assert_equal "body\n", mail.decoded
  bare = Cybertrain::InboundMail.parse("From: a@b.c\r\nSubject: none")
  assert_equal "none", bare.subject
  assert_equal "", bare.decoded
  assert_equal "", bare.message_id
end

test "Japanese charsets are converted; another charset is kept as bytes; bad UTF-8 is replaced" do
  # ISO-2022-JP: JIS X 0208, half-width katakana (ESC ( I), a Windows-31J
  # cell (NEC row 13's circled 1) and the wave dash as JIS reads it.
  jis = "Content-Type: text/plain; charset=ISO-2022-JP\r\n\r\n\e$B$3$s$K$A$O!A-!\e(IC\e(B ok\r\n".b
  part = Cybertrain::InboundMail.parse(jis).root
  assert part.converted?
  assert_equal "こんにちは〜①ﾃ ok\r\n", part.decoded
  # The subject as an encoded word in ISO-2022-JP.
  subject = "Subject: =?ISO-2022-JP?B?GyRCJUYlOSVIGyhC?=\r\n\r\n"
  assert_equal "テスト", Cybertrain::InboundMail.parse(subject).subject
  # Shift_JIS, read as Windows-31J: the wave dash is U+FF5E there.
  sjis = "Content-Type: text/plain; charset=Shift_JIS\r\n\r\n\x93\xFA\x96\x7B\x81\x60\xB1\x87\x40".b
  assert_equal "日本～ｱ①", Cybertrain::InboundMail.parse(sjis).decoded
  # EUC-JP, with a half-width katakana and a JIS X 0212 character.
  euc = "Content-Type: text/plain; charset=euc-jp\r\n\r\n\xC6\xFC\xCB\xDC\x8E\xB1\x8F\xB0\xA1".b
  assert_equal "日本ｱ\uFFFD", Cybertrain::InboundMail.parse(euc).decoded
  # A byte sequence the charset does not define, and windows-1252's 0x80..0x9F.
  assert_equal "\uFFFDa", Cybertrain::InboundMail.parse("Content-Type: text/plain; charset=sjis\r\n\r\n\xFDa".b).decoded
  assert_equal "\u20AC\u2019", Cybertrain::InboundMail.parse("Content-Type: text/plain; charset=windows-1252\r\n\r\n\x80\x92".b).decoded
  # A charset with no converter stays bytes.
  kr = "Content-Type: text/plain; charset=EUC-KR\r\n\r\n\xC7\xD1".b
  other = Cybertrain::InboundMail.parse(kr).root
  refute other.converted?
  assert_equal "\xC7\xD1".b, other.decoded
  bad = Cybertrain::InboundMail.parse("Content-Type: text/plain; charset=utf-8\r\n\r\nok \xFF".b)
  assert_equal "ok \uFFFD", bad.decoded
  assert bad.root.converted?
end

test "a multipart without its boundary is one part; bounds raise TooLarge" do
  odd = Cybertrain::InboundMail.parse("Content-Type: multipart/mixed\r\n\r\nno parts here")
  assert_equal 0, odd.root.parts.size
  deep = +""
  20.times { |i| deep << "Content-Type: multipart/mixed; boundary=b#{i}\r\n\r\n--b#{i}\r\n" }
  deep << "Content-Type: text/plain\r\n\r\nx\r\n"
  assert_raises("Cybertrain::InboundMail::TooLarge") { Cybertrain::InboundMail.parse(deep) }
  assert_raises("Cybertrain::InboundMail::TooLarge") do
    Cybertrain::InboundMail.parse("Subject: x\r\n\r\n" + ("a" * (Cybertrain::InboundMail::MAX_BYTES + 1)))
  end
end

test "fields: raw and decoded, every one of a name, parameters" do
  mail = Cybertrain::InboundMail.parse("Received: one\r\nreceived: two\r\nX-Note: =?iso-8859-1?Q?d=E9j=E0?=\r\n" \
                                        "Content-Type: text/plain; charset=\"UTF-8\"; format=flowed\r\n\r\nx")
  assert_equal ["one", "two"], mail.root.raw_headers("Received")
  assert_equal "déjà", mail.header("x-note")
  assert_equal "=?iso-8859-1?Q?d=E9j=E0?=", mail.root.raw_header("X-Note")
  assert_equal "utf-8", mail.root.charset
  assert_equal "flowed", mail.root.type_param("format")
end

Cybertrain::Test.run!
