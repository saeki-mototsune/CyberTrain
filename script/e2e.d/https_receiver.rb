# The HTTPS server script/static-e2e's binary makes its requests to: the
# framework's test receiver (cybertrain/test/http_receiver.rb) behind TLS, run
# by CRuby with this checkout on the load path. Its certificate, for
# localhost and 127.0.0.1, is signed by a CA of the tests' own, which it
# writes to CA_FILE; then it writes its port to PORT_FILE (by rename, never
# half-written) and answers every request "from the receiver" until killed.
#
# usage: ruby -I ROOT -I SPINEL_HTTP script/e2e.d/https_receiver.rb PORT_FILE CA_FILE
require "cybertrain/test/http_receiver"
require "cybertrain/test/tls"
receiver = Cybertrain::Test::HttpReceiver.new(body: "from the receiver", max: 1000, accept_window: 1200)
port = receiver.start(tls: "tls")
File.write(ARGV[1], Cybertrain::Test::ReceiverCertificates::CA)
File.write("#{ARGV[0]}.tmp", port.to_s)
File.rename("#{ARGV[0]}.tmp", ARGV[0])
sleep
