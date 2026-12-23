require "tmpdir"
require "cybertrain/test"
require "cybertrain/static_binary"
require_relative "support/file_tree"

# What a static binary does about CA certificates (cybertrain/static_binary.rb),
# with directories of this test in place of /etc/ssl. This program is an
# ordinary build: the functions are given `linked` and the paths. The
# binary itself is script/static-e2e's. CRuby-portable.
DIR = Dir.mktmpdir("cybertrain-static-binary")
Binary = Cybertrain::StaticBinary
NO_FILE = "#{DIR}/cert.pem"
HASHED = "#{DIR}/hashed"
PLAIN = "#{DIR}/plain"
BUNDLE = "#{DIR}/ca-bundle.crt"
OTHER = "#{DIR}/ca-bundle.pem"
BUNDLES = ["#{DIR}/none.crt", BUNDLE, OTHER]
FAILED = "SSL error: certificate verify failed (unable to get local issuer certificate)"

at_exit { FileTree.remove(DIR) }

Dir.mkdir(HASHED)
File.write("#{HASHED}/ca-certificates.crt", "bundle")
File.write("#{HASHED}/4a6481c9.0", "certificate")
Dir.mkdir(PLAIN)
File.write("#{PLAIN}/ca-certificates.crt", "bundle")
File.write(BUNDLE, "bundle")
File.write(OTHER, "bundle")

def without_store
  file = ENV["SSL_CERT_FILE"].to_s
  dir = ENV["SSL_CERT_DIR"].to_s
  ENV.delete("SSL_CERT_FILE")
  ENV.delete("SSL_CERT_DIR")
  yield
ensure
  file == "" ? ENV.delete("SSL_CERT_FILE") : ENV["SSL_CERT_FILE"] = file
  dir == "" ? ENV.delete("SSL_CERT_DIR") : ENV["SSL_CERT_DIR"] = dir
end

test "an ordinary build is not static and leaves the environment and messages alone" do
  refute Binary.linked?
  assert_equal "", Cybertrain::StaticParts::NOTICES
  without_store do
    assert_equal "", Binary.use_system_certificates(false, BUNDLES, NO_FILE, PLAIN)
    assert ENV["SSL_CERT_FILE"].nil?
    assert_equal FAILED, Binary.tls_failure(FAILED)
  end
end

test "OpenSSL's own store counts when it has a bundle or hashed certificates" do
  assert Binary.default_store?(BUNDLE, "#{DIR}/absent")
  assert Binary.default_store?(NO_FILE, HASHED)
  refute Binary.default_store?(NO_FILE, PLAIN)
  refute Binary.default_store?(NO_FILE, "#{DIR}/absent")
end

test "a static binary without a store of OpenSSL's takes the first bundle there is" do
  without_store do
    assert_equal BUNDLE, Binary.use_system_certificates(true, BUNDLES, NO_FILE, PLAIN)
    assert_equal BUNDLE, ENV["SSL_CERT_FILE"].to_s
  end
  without_store do
    assert_equal "", Binary.use_system_certificates(true, BUNDLES, NO_FILE, HASHED)
    assert_equal "", Binary.use_system_certificates(true, BUNDLES, OTHER, PLAIN)
    assert_equal "", Binary.use_system_certificates(true, ["#{DIR}/none.crt"], NO_FILE, PLAIN)
    assert ENV["SSL_CERT_FILE"].nil?
  end
end

test "SSL_CERT_FILE and SSL_CERT_DIR are the operator's" do
  without_store do
    ENV["SSL_CERT_FILE"] = "/etc/app/ca.pem"
    assert_equal "", Binary.use_system_certificates(true, BUNDLES, NO_FILE, PLAIN)
    assert_equal "/etc/app/ca.pem", ENV["SSL_CERT_FILE"].to_s
    ENV.delete("SSL_CERT_FILE")
    ENV["SSL_CERT_DIR"] = "/etc/app/certs"
    assert_equal "", Binary.use_system_certificates(true, BUNDLES, NO_FILE, PLAIN)
    assert ENV["SSL_CERT_FILE"].nil?
    assert_equal FAILED, Binary.explain(FAILED, true, ["/no/ca.crt"], NO_FILE, PLAIN)
  end
end

test "with no certificates on the machine a failed verification says so and names SSL_CERT_FILE" do
  without_store do
    told = Binary.explain(FAILED, true, ["/no/ca.crt", "/no/ca.pem"], NO_FILE, PLAIN)
    assert_equal "#{FAILED}; no CA bundle was found on this machine (looked for /no/ca.crt, /no/ca.pem): " \
                 "install its ca-certificates package, or set SSL_CERT_FILE to a file of CA certificates", told
    # Another failure, or a store that is there, is not about the bundle.
    assert_equal "wrong version number", Binary.explain("wrong version number", true, ["/no/ca.crt"], NO_FILE, PLAIN)
    assert_equal FAILED, Binary.explain(FAILED, true, BUNDLES, NO_FILE, PLAIN)
    assert_equal FAILED, Binary.explain(FAILED, true, ["/no/ca.crt"], NO_FILE, HASHED)
  end
end

Cybertrain::Test.run!
