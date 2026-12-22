# TLS for the in-process receivers, for a test whose application calls an
# https or wss URL, or delivers mail with tls "tls" or "starttls":
#
#   require "cybertrain/test/tls"
#
#   hook = Cybertrain::Test::HttpReceiver.new
#   hook.start(tls: "tls")          # hook.url is an https URL
#
# Requiring this file installs {OpenSSLReceiverTls} as {Test.receiver_tls},
# as cybertrain/net/tls does for the clients. It is required explicitly and
# by nothing else: it brings Spinel's openssl package. It does not require
# cybertrain/net/tls, which the application itself needs for https: a test
# that brought it would hide that it is missing.
#
# The certificates are fixed (below) and signed by a CA made for this file.
# The client under test verifies them as it verifies any other: a started
# TLS receiver points SSL_CERT_FILE at a file holding that CA, and the last
# one stopped puts the variable back. The openssl package reads the variable
# for every connection, so all of the framework's clients (the HTTP client,
# the feeds, the mailer, the telemetry sender) follow it, and none of them
# has a setting that trusts another CA.
#
# TLS ends in {OpenSSLReceiverFront}: a thread per connection that passes the
# decrypted bytes over a loopback connection to the receiver, which reads and
# writes plain TCPSockets as before. Its waits are IO.select in POLL slices,
# and it ends when the receiver closes its side, when the client is gone, or
# when a side takes nothing for `read_timeout` seconds.
require "openssl"
require "cybertrain/test/receiver"

module Cybertrain
  module Test
    # The certificates the receivers serve over TLS. For tests only: their
    # private key is public (it is here), so nothing may ever trust them
    # outside a test. The CA's own key was thrown away when they were made
    # (2026-12-22), and the CA is limited by name constraints to localhost,
    # 127.0.0.1, ::1 and wrong-name.test. P-256, valid from 2020 to 2120.
    # @api private
    module ReceiverCertificates
      # TEST ONLY: the CA of LOCALHOST and WRONG_NAME.
      CA = <<~PEM
        -----BEGIN CERTIFICATE-----
        MIICDTCCAbOgAwIBAgIQAN9h15mJtfUV0RtfkX9EpjAKBggqhkjOPQQDAjAzMTEw
        LwYDVQQDDChDeWJlclRyYWluIHRlc3Qtb25seSBDQSAobmV2ZXIgdHJ1c3QgaXQp
        MCAXDTIwMDEwMTAwMDAwMFoYDzIxMjAwMTAxMDAwMDAwWjAzMTEwLwYDVQQDDChD
        eWJlclRyYWluIHRlc3Qtb25seSBDQSAobmV2ZXIgdHJ1c3QgaXQpMFkwEwYHKoZI
        zj0CAQYIKoZIzj0DAQcDQgAE+iZJpWVZY9Z89T1sRKnz2ySUewXk+COhSLV+0n3M
        7Y1Efg7LItflG5bVFQvVlOHyuQZYCfG2Fkrb1uxfkIGuFKOBpjCBozASBgNVHRMB
        Af8ECDAGAQH/AgEAMA4GA1UdDwEB/wQEAwICBDAdBgNVHQ4EFgQU9fL6n7q1A4YL
        gWROE/1+2ZxW/W8wXgYDVR0eAQH/BFQwUqBQMAuCCWxvY2FsaG9zdDARgg93cm9u
        Zy1uYW1lLnRlc3QwCocIfwAAAf////8wIocgAAAAAAAAAAAAAAAAAAAAAf//////
        //////////////8wCgYIKoZIzj0EAwIDSAAwRQIgFcXNWVLOsGdbBDwjSH7Gersw
        bkRWa+W2GebODJEORBECIQD+old/45ENCUaItGIG2ZnMpyjZj0aXtwLA7+cpvjVn
        wQ==
        -----END CERTIFICATE-----
      PEM

      # TEST ONLY: localhost, 127.0.0.1 and ::1.
      LOCALHOST = <<~PEM
        -----BEGIN CERTIFICATE-----
        MIIB7TCCAZKgAwIBAgIQAPGx0bJAZI2XT2N5/kUBCzAKBggqhkjOPQQDAjAzMTEw
        LwYDVQQDDChDeWJlclRyYWluIHRlc3Qtb25seSBDQSAobmV2ZXIgdHJ1c3QgaXQp
        MCAXDTIwMDEwMTAwMDAwMFoYDzIxMjAwMTAxMDAwMDAwWjAUMRIwEAYDVQQDDAls
        b2NhbGhvc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAT5exLNNA1RmtTmWB/6
        r+RvrdoaKkw3vHSzCVCjQF0/4yLIkvdPPtwL/SDbZ17kBEqU59R2llvcqSfLMALu
        jEH2o4GkMIGhMCwGA1UdEQQlMCOCCWxvY2FsaG9zdIcEfwAAAYcQAAAAAAAAAAAA
        AAAAAAAAATAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAK
        BggrBgEFBQcDATAdBgNVHQ4EFgQU5H9d3zPA/XAimN+6MwO8S3TIqgEwHwYDVR0j
        BBgwFoAU9fL6n7q1A4YLgWROE/1+2ZxW/W8wCgYIKoZIzj0EAwIDSQAwRgIhANoe
        IjURINsFWtZlTblywhIAanaRm7xXEK6slciWOl0BAiEAmWLwGNi7oA4zLajxjzln
        ISj5f8KoQKeWzBZPyX5gowg=
        -----END CERTIFICATE-----
      PEM

      # TEST ONLY: wrong-name.test, which no receiver is reached by.
      WRONG_NAME = <<~PEM
        -----BEGIN CERTIFICATE-----
        MIIB4DCCAYagAwIBAgIQAOKqJ+01L6j7Zn/EjvS5CDAKBggqhkjOPQQDAjAzMTEw
        LwYDVQQDDChDeWJlclRyYWluIHRlc3Qtb25seSBDQSAobmV2ZXIgdHJ1c3QgaXQp
        MCAXDTIwMDEwMTAwMDAwMFoYDzIxMjAwMTAxMDAwMDAwWjAaMRgwFgYDVQQDDA93
        cm9uZy1uYW1lLnRlc3QwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAT5exLNNA1R
        mtTmWB/6r+RvrdoaKkw3vHSzCVCjQF0/4yLIkvdPPtwL/SDbZ17kBEqU59R2llvc
        qSfLMALujEH2o4GSMIGPMBoGA1UdEQQTMBGCD3dyb25nLW5hbWUudGVzdDAMBgNV
        HRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAKBggrBgEFBQcDATAd
        BgNVHQ4EFgQU5H9d3zPA/XAimN+6MwO8S3TIqgEwHwYDVR0jBBgwFoAU9fL6n7q1
        A4YLgWROE/1+2ZxW/W8wCgYIKoZIzj0EAwIDSAAwRQIgCPlksK21SGF5IiaObLrl
        e4Pt8gTeoxMjNe68o/HyxNsCIQDuWjWGYhQdnRaaGD1oJUldY42cYNKhUaN0NFU0
        gWuaHQ==
        -----END CERTIFICATE-----
      PEM

      # TEST ONLY: the names of LOCALHOST, signed by itself.
      UNTRUSTED = <<~PEM
        -----BEGIN CERTIFICATE-----
        MIIBrDCCAVKgAwIBAgIQANkRWyyH9sXx7iDngPCjTDAKBggqhkjOPQQDAjAUMRIw
        EAYDVQQDDAlsb2NhbGhvc3QwIBcNMjAwMTAxMDAwMDAwWhgPMjEyMDAxMDEwMDAw
        MDBaMBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMGByqGSM49AgEGCCqGSM49AwEH
        A0IABPl7Es00DVGa1OZYH/qv5G+t2hoqTDe8dLMJUKNAXT/jIsiS908+3Av9INtn
        XuQESpTn1HaWW9ypJ8swAu6MQfajgYMwgYAwLAYDVR0RBCUwI4IJbG9jYWxob3N0
        hwR/AAABhxAAAAAAAAAAAAAAAAAAAAABMAwGA1UdEwEB/wQCMAAwDgYDVR0PAQH/
        BAQDAgeAMBMGA1UdJQQMMAoGCCsGAQUFBwMBMB0GA1UdDgQWBBTkf13fM8D9cCKY
        37ozA7xLdMiqATAKBggqhkjOPQQDAgNIADBFAiEA4ZHv+wM8/D5nYhomAYfKnWOK
        wyApZnbZ1PMiJYu4VPkCIGPEfjjn2ewk8vY6zEfSgXemFX4lNBv01uw1moII4zDb
        -----END CERTIFICATE-----
      PEM

      # TEST ONLY, not a secret: the private key of the three certificates.
      KEY = <<~PEM
        -----BEGIN PRIVATE KEY-----
        MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgvBbxoX38Orajbyq4
        5MrnFDvvSxH4+Xj/hfveKP/iGeahRANCAAT5exLNNA1RmtTmWB/6r+RvrdoaKkw3
        vHSzCVCjQF0/4yLIkvdPPtwL/SDbZ17kBEqU59R2llvcqSfLMALujEH2
        -----END PRIVATE KEY-----
      PEM
    end

    # One connection's TLS. The handshake runs on the receiver's thread, the
    # rest on the front's own; the SSLSocket is never used by two at once.
    # @api private
    class OpenSSLReceiverFront < ReceiverFront
      # Bytes read from a side at a time (a TLS record's most).
      CHUNK = 16_384

      def initialize(sock, context)
        super()
        @client = sock
        @ssl = OpenSSL::SSL::SSLSocket.new(sock, context)
        @ssl.sync_close = false
        @patience = 1.0
        @front_thread = nil
        # What one side sent and the other has not taken yet.
        @upward = String.new
        @downward = String.new
        @client_done = false
        @inner_done = false
      end

      def front_step
        step = @ssl.accept_nonblock(exception: false)
        return WANTS_READ if step == :wait_readable
        return WANTS_WRITE if step == :wait_writable

        DONE
      rescue OpenSSL::SSL::SSLError, SystemCallError, IOError
        FAILED
      end

      def front_run(port, patience)
        @patience = patience
        @front_thread = front_spawn(TCPSocket.new("127.0.0.1", port))
        nil
      end

      def front_finish(patience)
        thread = @front_thread
        if thread.nil?
          @ssl.sysclose
          return nil
        end
        @patience = patience
        thread.join(patience + 1.0)
        @front_thread = nil
        nil
      end

      # NOTES rule 21: the socket reaches the thread through this parameter.
      def front_spawn(inner)
        Thread.new { front_pass(inner) }
      end

      # Passes bytes both ways until the receiver has closed its side and
      # the client has taken what it wrote. The close_notify goes out here.
      def front_pass(inner)
        moved_at = Receiver.now
        until @inner_done && @downward.empty?
          if front_move_up(inner) | front_move_down(inner)
            moved_at = Receiver.now
          else
            waiting = !@upward.empty? || !@downward.empty?
            break if waiting && Receiver.now - moved_at >= @patience

            moved_at = Receiver.now unless waiting
            front_wait(inner)
          end
        end
        nil
      rescue OpenSSL::SSL::SSLError, SystemCallError, IOError
        # One side is gone without a proper close: the other is closed too.
        nil
      ensure
        inner.close unless inner.closed?
        @ssl.sysclose
      end

      # A read from the client or a write to the receiver. True when bytes,
      # or the client's end of stream, moved. That end is passed on as a
      # half-close: the receiver may still answer.
      def front_move_up(inner)
        return front_write_up(inner) unless @upward.empty?
        return false if @client_done

        got = @ssl.read_nonblock(CHUNK, exception: false)
        return false if got == :wait_readable || got == :wait_writable

        if got.nil?
          @client_done = true
          inner.shutdown(Socket::SHUT_WR)
        else
          @upward = got.to_s
        end
        true
      end

      def front_write_up(inner)
        n = inner.write_nonblock(@upward, exception: false)
        return false if n == :wait_writable

        @upward = OpenSSLReceiverFront.rest_after(@upward, n.to_i)
        true
      end

      # The same from the receiver to the client.
      def front_move_down(inner)
        unless @downward.empty?
          # A write that could not go is retried with the same bytes.
          n = @ssl.write_nonblock(@downward, exception: false)
          return false if n == :wait_writable || n == :wait_readable

          @downward = OpenSSLReceiverFront.rest_after(@downward, n.to_i)
          return true
        end
        return false if @inner_done

        got = inner.read_nonblock(CHUNK, exception: false)
        return false if got == :wait_readable

        if got.nil?
          @inner_done = true
          @upward = String.new
          @client_done = true
        else
          @downward = got.to_s
        end
        true
      end

      # Waits for a side that can move something, at most POLL seconds.
      def front_wait(inner)
        reads = [@client]
        reads.clear if @client_done || !@upward.empty?
        reads << inner if !@inner_done && @downward.empty?
        writes = [inner]
        writes.clear if @upward.empty?
        writes << @client unless @downward.empty?
        IO.select(reads, writes, nil, Receiver::POLL)
        nil
      end

      def self.rest_after(bytes, count)
        return String.new if count >= bytes.bytesize

        bytes.byteslice(count, bytes.bytesize - count)
      end
    end

    # The {ReceiverTls} that works, installed when this file is required.
    # @api private
    class OpenSSLReceiverTls < ReceiverTls
      def initialize
        super
        @trust_lock = Mutex.new
        @trust_count = 0
        @trust_file = ""
        @trust_before = ""
      end

      def tls_ready?
        true
      end

      # The first call writes the CA to a new file and points SSL_CERT_FILE
      # at it. The variable replaces the bundle it named before, so that
      # one's certificates are copied in front; the system's own bundle is
      # not read meanwhile (its SSL_CERT_DIR still is).
      def tls_trust
        @trust_lock.synchronize do
          trust_begin if @trust_count == 0
          @trust_count += 1
        end
        nil
      end

      # The last call puts SSL_CERT_FILE back, unless the test has set
      # another value since, and deletes the file.
      def tls_distrust
        @trust_lock.synchronize do
          @trust_count -= 1 if @trust_count > 0
          trust_end if @trust_count == 0
        end
        nil
      end

      def tls_front(sock, certificate)
        pem = case certificate
              when :wrong_name then ReceiverCertificates::WRONG_NAME
              when :untrusted then ReceiverCertificates::UNTRUSTED
              else ReceiverCertificates::LOCALHOST
              end
        context = OpenSSL::SSL::SSLContext.new
        context.add_certificate(OpenSSL::X509::Certificate.new(pem), OpenSSL::PKey.read(ReceiverCertificates::KEY))
        OpenSSLReceiverFront.new(sock, context)
      end

      private

      def trust_begin
        before = ENV["SSL_CERT_FILE"].to_s
        bundle = String.new
        bundle << File.binread(before) << "\n" if !before.empty? && File.file?(before) && File.readable?(before)
        bundle << ReceiverCertificates::CA
        dir = ENV["TMPDIR"].to_s
        dir = "/tmp" if dir.empty?
        unique = OpenSSL::Random.random_bytes(8).unpack1("H*").to_s
        path = File.join(dir, "cybertrain-test-ca-#{Process.pid}-#{unique}.pem")
        file = File.open(path, File::WRONLY | File::CREAT | File::EXCL | File::BINARY, 0o600)
        begin
          file.write(bundle)
        ensure
          file.close
        end
        @trust_before = before
        @trust_file = path
        ENV["SSL_CERT_FILE"] = path
        nil
      end

      def trust_end
        path = @trust_file
        return nil if path.empty?

        if ENV["SSL_CERT_FILE"].to_s == path
          if @trust_before.empty?
            ENV.delete("SSL_CERT_FILE")
          else
            ENV["SSL_CERT_FILE"] = @trust_before
          end
        end
        File.delete(path) if File.exist?(path)
        @trust_file = ""
        nil
      end
    end

    Test.receiver_tls = OpenSSLReceiverTls.new
  end
end
