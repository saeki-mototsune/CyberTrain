# SSL_CERT_FILE and SSL_CERT_DIR in the CRuby preview. CRuby's openssl reads
# them once, when it loads, into a default store every context shares; Spinel's
# openssl package reads them for every connection, and a test over TLS changes
# the first while it runs (cybertrain/test/tls.rb). Here a context made after
# they changed gets a store of its own, read as they are then.
require "openssl"

module Cybertrain
  module Preview
    # Prepended to OpenSSL::SSL::SSLContext.
    module TrustStore
      VARIABLES = ["SSL_CERT_FILE", "SSL_CERT_DIR"].freeze
      LOADED_WITH = VARIABLES.map { |name| ENV[name] }.freeze

      def set_params(params = {})
        merged = super
        if cert_store.equal?(OpenSSL::SSL::SSLContext::DEFAULT_CERT_STORE) &&
           VARIABLES.map { |name| ENV[name] } != LOADED_WITH
          store = OpenSSL::X509::Store.new
          store.set_default_paths
          self.cert_store = store
        end
        merged
      end
    end
  end
end

# Through public_send: YARD (script/api-docs) warns about a mixin into a class
# it has not read.
OpenSSL::SSL::SSLContext.public_send(:prepend, Cybertrain::Preview::TrustStore)
