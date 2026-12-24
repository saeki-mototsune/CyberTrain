require "tmpdir"
require "cybertrain/test"
require "cybertrain/static_binary"
require_relative "support/file_tree"

# What a static binary does about CA certificates (cybertrain/static_binary.rb),
# with files of this test in place of the distributions'. This program is an
# ordinary build: the functions are given `linked` and the paths. The
# binary itself is script/static-e2e's. CRuby-portable.
DIR = Dir.mktmpdir("cybertrain-static-binary")
Binary = Cybertrain::StaticBinary
BUNDLE = "#{DIR}/ca-bundle.crt"
OTHER = "#{DIR}/ca-bundle.pem"
BUNDLES = ["#{DIR}/none.crt", BUNDLE, OTHER]
FAILED = "SSL error: certificate verify failed (unable to get local issuer certificate)"

at_exit { FileTree.remove(DIR) }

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
  assert Binary.opens_libraries?
  assert_equal "", Cybertrain::StaticParts::NOTICES
  without_store do
    assert_equal "", Binary.use_system_certificates(false, BUNDLES)
    assert ENV["SSL_CERT_FILE"].nil?
    assert_equal FAILED, Binary.tls_failure(FAILED)
  end
end

# A distribution keeps its bundle beside a directory where an administrator
# adds a certificate of their own: OpenSSL reads that directory by itself,
# whatever SSL_CERT_FILE names.
test "a static binary takes the first bundle there is" do
  without_store do
    assert_equal BUNDLE, Binary.use_system_certificates(true, BUNDLES)
    assert_equal BUNDLE, ENV["SSL_CERT_FILE"].to_s
    assert ENV["SSL_CERT_DIR"].nil?
  end
  without_store do
    assert_equal "", Binary.use_system_certificates(true, ["#{DIR}/none.crt"])
    assert ENV["SSL_CERT_FILE"].nil?
  end
end

test "SSL_CERT_FILE and SSL_CERT_DIR are the operator's" do
  without_store do
    ENV["SSL_CERT_FILE"] = "/etc/app/ca.pem"
    assert_equal "", Binary.use_system_certificates(true, BUNDLES)
    assert_equal "/etc/app/ca.pem", ENV["SSL_CERT_FILE"].to_s
    ENV.delete("SSL_CERT_FILE")
    ENV["SSL_CERT_DIR"] = "/etc/app/certs"
    assert_equal "", Binary.use_system_certificates(true, BUNDLES)
    assert ENV["SSL_CERT_FILE"].nil?
    assert_equal FAILED, Binary.explain(FAILED, true, ["/no/ca.crt"])
  end
end

test "with no bundle on the machine a failed verification says so and names SSL_CERT_FILE" do
  without_store do
    told = Binary.explain(FAILED, true, ["/no/ca.crt", "/no/ca.pem"])
    assert_equal "#{FAILED}; no CA bundle was found on this machine (looked for /no/ca.crt, /no/ca.pem): " \
                 "install its ca-certificates package, or set SSL_CERT_FILE to a file of CA certificates", told
    # Another failure, or a bundle that is there, is not about the bundle.
    assert_equal "wrong version number", Binary.explain("wrong version number", true, ["/no/ca.crt"])
    assert_equal FAILED, Binary.explain(FAILED, true, BUNDLES)
  end
end

Cybertrain::Test.run!
