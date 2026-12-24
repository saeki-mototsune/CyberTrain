# The public/ files behind test/fixtures/embed_public/gen/public.rb. They
# are spelled out here, not committed as files: their bytes (NUL, CRLF, no
# final newline) are what the gate and an editor would change.
# test/gen_public.rb writes them to disk and checks that the generator emits
# the fixture for them; test/gen_public_compiles.rb reads the fixture back.
module EmbeddedPublic
  PATHS = [".well-known/security.txt", "all.bin", "assets/.manifest", "assets/app-1a2b3c4d.css", "caf\u00e9.txt",
           "empty.txt", "escapes.txt"]

  # Every byte value twice, up then down, so that each has another neighbour.
  def self.all_bytes
    bytes = Array.new(0) { 0 }
    i = 0
    while i < 512
      bytes << (i < 256 ? i : 511 - i)
      i += 1
    end
    bytes
  end

  # What a literal could read wrongly: an escape before a hex digit, the
  # three interpolations, a backslash before a letter that escapes, both
  # quotes, CRLF, UTF-8 text.
  def self.escapes
    "\x0Aa\x001\xFFf\x7F0".b + "\#{x} \#$x \#@x # \\n \\x41 \\ \" '\r\n".b + "caf\u00e9".b
  end

  def self.bytes_of(path)
    case path
    when ".well-known/security.txt" then "Contact: mailto:security@example.com\n".b
    when "all.bin" then EmbeddedPublic.all_bytes.pack("C*")
    when "assets/.manifest" then "app.css 1a2b3c4d\n".b
    when "assets/app-1a2b3c4d.css" then "body { color: #123456; }\n".b
    when "caf\u00e9.txt" then "caf\u00e9\n".b
    when "escapes.txt" then EmbeddedPublic.escapes
    else "".b
    end
  end
end
