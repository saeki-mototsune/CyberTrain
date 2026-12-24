# What differs at run time in a binary made by `cybertrain build --static` or
# `--target=`
# (StaticParts::LINKED): it carries its own OpenSSL, and finds the machine's
# CA certificates by itself. In an ordinary build nothing here does anything.
require "cybertrain/static_parts"

module Cybertrain
  # @api private
  module StaticBinary
    # The CA bundles looked for when neither SSL_CERT_FILE nor SSL_CERT_DIR
    # is set, in this order: Debian and Ubuntu, Fedora and RHEL, openSUSE,
    # macOS / Alpine / the BSDs.
    CA_BUNDLES = ["/etc/ssl/certs/ca-certificates.crt", "/etc/pki/tls/certs/ca-bundle.crt",
                  "/etc/ssl/ca-bundle.pem", "/etc/ssl/cert.pem"].freeze

    def self.linked?
      StaticParts::LINKED
    end

    def self.opens_libraries?
      StaticParts::OPENS_LIBRARIES
    end

    # The first of bundles that exists, or "".
    def self.first_bundle(bundles)
      i = 0
      while i < bundles.size
        return bundles[i] if File.file?(bundles[i])

        i += 1
      end
      ""
    end

    # Whether the environment names a CA store.
    def self.store_named?
      ENV["SSL_CERT_FILE"].to_s != "" || ENV["SSL_CERT_DIR"].to_s != ""
    end

    # Points OpenSSL at the machine's bundle, through SSL_CERT_FILE. The
    # variable serves every connection of the process, the mysql driver's
    # and the application's own too. OpenSSL also reads /etc/ssl/certs by
    # itself (CLI::StaticToolchain::OPENSSL_OPTIONS, --openssldir), so a
    # certificate an administrator added there, by the hash of its subject,
    # counts with those of the bundle. Called while the file loads, before
    # any thread starts.
    # @return [String] the bundle, "" when there was nothing to do
    def self.use_system_certificates(linked, bundles)
      return "" if !linked || store_named?

      bundle = first_bundle(bundles)
      ENV["SSL_CERT_FILE"] = bundle unless bundle == ""
      bundle
    end

    # message, the text of a failed TLS handshake, with what to do about it
    # when the certificate could not be checked because a static binary
    # found no CA bundle on this machine.
    def self.tls_failure(message)
      explain(message, linked?, CA_BUNDLES)
    end

    def self.explain(message, linked, bundles)
      return message if !linked || !message.include?("certificate verify failed")
      return message if store_named? || first_bundle(bundles) != ""

      "#{message}; no CA bundle was found on this machine (looked for #{bundles.join(", ")}): " \
        "install its ca-certificates package, or set SSL_CERT_FILE to a file of CA certificates"
    end
  end

  StaticBinary.use_system_certificates(StaticBinary.linked?, StaticBinary::CA_BUNDLES)
end
