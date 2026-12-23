# What differs at run time in a binary made by `cybertrain build --static`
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

    # Where the OpenSSL of a static binary looks by itself: a bundle, and a
    # directory of certificates named by the hash of their subject
    # (CLI::StaticToolchain::OPENSSL_OPTIONS, --openssldir).
    DEFAULT_FILE = "/etc/ssl/cert.pem"
    DEFAULT_DIR = "/etc/ssl/certs"

    def self.linked?
      StaticParts::LINKED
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

    # Whether OpenSSL finds certificates by itself in file or dir. A
    # directory without hashed names, such as one that holds only a
    # distribution's bundle, is one it finds nothing in.
    def self.default_store?(file, dir)
      return true if File.file?(file)
      return false unless File.directory?(dir)

      Dir.children(dir).any? { |name| name.match?(/\A[0-9a-f]{8}\.[0-9]+\z/) }
    end

    # Whether the environment names a CA store.
    def self.store_named?
      ENV["SSL_CERT_FILE"].to_s != "" || ENV["SSL_CERT_DIR"].to_s != ""
    end

    # Points OpenSSL at the machine's bundle, through SSL_CERT_FILE, where
    # the distribution keeps it elsewhere than OpenSSL looks. The variable
    # serves every connection of the process, the mysql driver's and the
    # application's own too. OpenSSL's own store is preferred when it has
    # certificates: from a directory it reads only those it needs, and a
    # bundle named by the variable is read again for each connection.
    # Called while the file loads, before any thread starts.
    # @return [String] the bundle, "" when there was nothing to do
    def self.use_system_certificates(linked, bundles, file, dir)
      return "" if !linked || store_named? || default_store?(file, dir)

      bundle = first_bundle(bundles)
      ENV["SSL_CERT_FILE"] = bundle unless bundle == ""
      bundle
    end

    # message, the text of a failed TLS handshake, with what to do about it
    # when the certificate could not be checked because a static binary
    # found no CA certificates on this machine.
    def self.tls_failure(message)
      explain(message, linked?, CA_BUNDLES, DEFAULT_FILE, DEFAULT_DIR)
    end

    def self.explain(message, linked, bundles, file, dir)
      return message if !linked || !message.include?("certificate verify failed")
      return message if store_named? || default_store?(file, dir) || first_bundle(bundles) != ""

      "#{message}; no CA bundle was found on this machine (looked for #{bundles.join(", ")}): " \
        "install its ca-certificates package, or set SSL_CERT_FILE to a file of CA certificates"
    end
  end

  StaticBinary.use_system_certificates(StaticBinary.linked?, StaticBinary::CA_BUNDLES,
                                       StaticBinary::DEFAULT_FILE, StaticBinary::DEFAULT_DIR)
end
