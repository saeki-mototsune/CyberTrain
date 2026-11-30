# Cybertrain::DB::MySQL::Net TLS: the driver's TLS over a connected
# TcpStream, the copy of cybertrain/net/tls.rb a MySQL session uses
# (docs/design.md D100). ssl_mode=verify, the default, connects over it.
#
# It requires Spinel's openssl package, which links the system libssl and
# libcrypto. What the handshake checks is the openssl package's, which is
# CRuby's `SSLContext#set_params`: VERIFY_PEER against the operating
# system's trust store (SSL_CTX_set_default_verify_paths, so SSL_CERT_FILE /
# SSL_CERT_DIR point it elsewhere), the certificate's name against the host
# name (SSL_set1_host, no partial wildcards), SNI with the same name, and
# TLS 1.2 as the floor. The host name is the URL's, while the connection
# goes to an address it resolved to once: the certificate is checked
# against the name the caller asked for.
#
# Every step is non-blocking (connect_nonblock / read_nonblock /
# write_nonblock with exception: false), and each wait is bounded by the
# exchange's Timer, like the plain TCP layer's.
require "openssl"
require "cybertrain/db/mysql/net"

module Cybertrain
  module DB
    module MySQL
      module Net
        # TLS over a connected {TcpStream}.
        class TlsStream < Stream
          def initialize(tcp, ssl)
            @tcp = tcp
            @ssl = ssl
          end

          def stream_label
            @tcp.stream_label
          end

          # The handshake, one non-blocking step at a time; each wait is in
          # the direction OpenSSL asks for (a handshake needs both).
          #
          # Once it has begun, a socket-level failure is a failed handshake
          # too: a peer that does not speak TLS answers the ClientHello with
          # plain text and closes, and whether OpenSSL then reports a bad
          # record (an SSLError) or the reset / EOF / broken pipe that
          # followed it (SystemCallError, IOError) depends on timing and on
          # the kernel. Both are TlsError, so the caller sees one error
          # class on every platform.
          def handshake(timer)
            while true
              step = @ssl.connect_nonblock(exception: false)
              if step == :wait_readable
                @tcp.await_readable(timer, "in the TLS handshake")
              elsif step == :wait_writable
                @tcp.await_writable(timer, "in the TLS handshake")
              else
                return nil
              end
            end
            nil
          rescue OpenSSL::SSL::SSLError => e
            raise TlsError, "#{@tcp.stream_label}: TLS handshake failed: #{TlsStream.reason(e.message)}"
          rescue SystemCallError
            raise TlsError, "#{@tcp.stream_label}: TLS handshake failed: the connection was reset"
          rescue IOError
            raise TlsError, "#{@tcp.stream_label}: TLS handshake failed: the connection closed"
          end

          # The openssl package's message without its own "SSL_connect
          # returned an error: TLS handshake failed: " lead, which would
          # repeat ours.
          def self.reason(message)
            text = message.to_s
            lead = "SSL_connect returned an error: "
            text = text.byteslice(lead.bytesize, text.bytesize - lead.bytesize) if text.start_with?(lead)
            again = "TLS handshake failed: "
            text = text.byteslice(again.bytesize, text.bytesize - again.bytesize) if text.start_with?(again)
            text
          end

          # Tries the record layer first: bytes it has already decrypted are
          # not visible as readability on the socket.
          def stream_read(max, timer)
            while true
              got = @ssl.read_nonblock(max, exception: false)
              if got == :wait_readable
                @tcp.await_readable(timer, "reading")
              elsif got == :wait_writable
                @tcp.await_writable(timer, "reading")
              elsif got.nil?
                return ""
              else
                return got.to_s
              end
            end
            ""
          rescue OpenSSL::SSL::SSLError => e
            # A peer that closes without close_notify is end of stream; a
            # MySQL frame cut short by it is still a lost connection.
            return "" if e.message.downcase.include?("unexpected eof")

            raise TlsError, "#{@tcp.stream_label}: TLS read failed: #{e.message}"
          rescue SystemCallError, IOError
            raise ConnectError, "#{@tcp.stream_label}: connection reset while reading"
          end

          # OpenSSL wants a write that could not finish retried with the
          # same bytes, so each piece is retried as it is until it goes
          # (without partial-write mode SSL_write sends a piece whole or not
          # at all).
          def stream_write(data, timer)
            s = data.to_s # NOTES rule 62
            total = s.bytesize
            sent = 0
            while sent < total
              size = total - sent
              size = 16_384 if size > 16_384
              piece = s.byteslice(sent, size)
              n = @ssl.write_nonblock(piece, exception: false)
              while n == :wait_writable || n == :wait_readable
                if n == :wait_writable
                  @tcp.await_writable(timer, "writing")
                else
                  @tcp.await_readable(timer, "writing")
                end
                n = @ssl.write_nonblock(piece, exception: false)
              end
              raise ConnectError, "#{@tcp.stream_label}: the connection closed while writing" if n.nil?

              sent += n.to_i
            end
            nil
          rescue OpenSSL::SSL::SSLError => e
            raise TlsError, "#{@tcp.stream_label}: TLS write failed: #{e.message}"
          rescue SystemCallError, IOError
            raise ConnectError, "#{@tcp.stream_label}: connection reset while writing"
          end

          def stream_close
            @ssl.sysclose
            @tcp.stream_close
            nil
          end
        end

        # A TlsStream over `tcp`, handshake done, the certificate verified
        # against `host`. Closes `tcp` when the handshake fails.
        # @return [Stream]
        def self.tls_wrap(tcp, host, timer)
          context = OpenSSL::SSL::SSLContext.new
          context.set_params # VERIFY_PEER and host-name checking (CRuby's default is VERIFY_NONE)
          ssl = OpenSSL::SSL::SSLSocket.new(tcp.tcp_socket, context)
          ssl.hostname = host.to_s
          ssl.sync_close = false
          stream = TlsStream.new(tcp, ssl)
          begin
            stream.handshake(timer)
          rescue Cybertrain::DB::MySQL::Net::Error => e # full name: NOTES rule 70
            stream.stream_close
            raise e
          end
          stream
        end
      end
    end
  end
end
