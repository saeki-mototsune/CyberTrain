# A certificate authority and server certificates for the framework tests that
# run a TLS server inside the program (each one
# `require_relative "support/tls_test_ca"`). Not a test program itself:
# script/gate and script/test-shard read test/*.rb only.
#
# The keys are P-256, everything is valid to 2126, and the authorities'
# private keys were thrown away once they had signed: to change a
# certificate, make all of them again. For each leaf, NAME being the name
# and CA the authority's files:
#
#   openssl ecparam -name prime256v1 -genkey -noout | openssl pkcs8 -topk8 -nocrypt -out leaf.key
#   openssl req -new -key leaf.key -subj "/CN=NAME" | openssl x509 -req -CA CA.pem -CAkey CA.key \
#     -days 36500 -out leaf.pem -extfile EXT
#
# with subjectAltName=DNS:NAME, basicConstraints=CA:FALSE,
# extendedKeyUsage=serverAuth and the two key identifiers in EXT.
#
# A client trusts CA_PEM through SSL_CERT_FILE, as it would the operating
# system's store. The variable is the process's, and CRuby's openssl reads it
# when it loads, so a test sets it before it requires anything that loads
# openssl:
#
#   require_relative "support/tls_test_ca"
#   ENV["SSL_CERT_FILE"] = TlsTestCa.write_ca_file("mailer")
#   require "cybertrain/net/tls"
module TlsTestCa
  # The authority the tests trust.
  CA_PEM = <<~PEM
-----BEGIN CERTIFICATE-----
MIIBoTCCAUegAwIBAgIUe9O/tqYVRAjQWzm3j8fBuTTEyzwwCgYIKoZIzj0EAwIw
HTEbMBkGA1UEAwwSQ3liZXJUcmFpbiBUZXN0IENBMCAXDTI2MTIyMjA1MDE0NFoY
DzIxMjYxMTI4MDUwMTQ0WjAdMRswGQYDVQQDDBJDeWJlclRyYWluIFRlc3QgQ0Ew
WTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAAQAFvk0tDMVKi99Ddf3UdSOGuY9Z9m2
/a9DA2iCgGeH+ckix1wTMix0JCLSbaDkC6oWBYQ8HVxspjMx7+UOpohVo2MwYTAd
BgNVHQ4EFgQUoDhYkeBuT0Vr9CvH0SXNNSCLrqkwHwYDVR0jBBgwFoAUoDhYkeBu
T0Vr9CvH0SXNNSCLrqkwDwYDVR0TAQH/BAUwAwEB/zAOBgNVHQ8BAf8EBAMCAYYw
CgYIKoZIzj0EAwIDSAAwRQIhALrCmQSva2Fj8lHtrovh9RYI3nmtVP+byRF0LKrs
/yFjAiB0J8bAlOPPKD/C6qGO63jinbug24S3KycYkHfWXBH5Yg==
-----END CERTIFICATE-----
PEM

  # For "localhost", signed by CA_PEM.
  LOCALHOST_CERT_PEM = <<~PEM
-----BEGIN CERTIFICATE-----
MIIBvjCCAWWgAwIBAgIUeCksw4L4vNbD8P93tyXOZ7UOr7AwCgYIKoZIzj0EAwIw
HTEbMBkGA1UEAwwSQ3liZXJUcmFpbiBUZXN0IENBMCAXDTI2MTIyMjA1MDE0NFoY
DzIxMjYxMTI4MDUwMTQ0WjAUMRIwEAYDVQQDDAlsb2NhbGhvc3QwWTATBgcqhkjO
PQIBBggqhkjOPQMBBwNCAASy1fWgcPzYQZgtIfYhMUz9f3demNYulxmni9L7/YTT
j1uvhar5ICuMODbD4Fkz0UjZ+4JnhvXYIAgOc7QbPK6uo4GJMIGGMBQGA1UdEQQN
MAuCCWxvY2FsaG9zdDAJBgNVHRMEAjAAMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUE
DDAKBggrBgEFBQcDATAdBgNVHQ4EFgQUr/qOKdBQjTviDZsnLsI75QTD7IgwHwYD
VR0jBBgwFoAUoDhYkeBuT0Vr9CvH0SXNNSCLrqkwCgYIKoZIzj0EAwIDRwAwRAIg
K0R0iURnOWgRHF1/ADyXQu/2f/vIwD8uY/UVK/mb/tYCIFBA2Jq/h7jWc2veqjqh
nd4tKOm8R4CKZT+DHxv/BWZJ
-----END CERTIFICATE-----
PEM
  LOCALHOST_KEY_PEM = <<~PEM
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgzsyg7hdNC8fFVz+F
KEHNO89qdY4ZhD8LuuegbZXli7OhRANCAASy1fWgcPzYQZgtIfYhMUz9f3demNYu
lxmni9L7/YTTj1uvhar5ICuMODbD4Fkz0UjZ+4JnhvXYIAgOc7QbPK6u
-----END PRIVATE KEY-----
PEM

  # For "other.example", signed by CA_PEM: a trusted certificate for another
  # name.
  OTHER_NAME_CERT_PEM = <<~PEM
-----BEGIN CERTIFICATE-----
MIIBxzCCAW2gAwIBAgIUKwwPRM7v2ylCbDOr4OQ9bm+exkEwCgYIKoZIzj0EAwIw
HTEbMBkGA1UEAwwSQ3liZXJUcmFpbiBUZXN0IENBMCAXDTI2MTIyMjA1MDE0NFoY
DzIxMjYxMTI4MDUwMTQ0WjAYMRYwFAYDVQQDDA1vdGhlci5leGFtcGxlMFkwEwYH
KoZIzj0CAQYIKoZIzj0DAQcDQgAEA1jyYyXZhHY3O15njsnPAqj5GwdRkPy5OEzQ
Efu58ysHo40joG6QgqNSBybkHH+agwkfPPo3qiCwgUPEw0WnKKOBjTCBijAYBgNV
HREEETAPgg1vdGhlci5leGFtcGxlMAkGA1UdEwQCMAAwDgYDVR0PAQH/BAQDAgeA
MBMGA1UdJQQMMAoGCCsGAQUFBwMBMB0GA1UdDgQWBBRzR28fgssxiW9RPVvhyuZ6
GQcQUDAfBgNVHSMEGDAWgBSgOFiR4G5PRWv0K8fRJc01IIuuqTAKBggqhkjOPQQD
AgNIADBFAiEAlV4BTwh7j7igoRNoctwaZ9NGOIitoMko5ZD1zEIdFvoCIARpUAgH
jsFv1sKH9nN5vmLpSx9TD87XcV9RuJY3/Xw9
-----END CERTIFICATE-----
PEM
  OTHER_NAME_KEY_PEM = <<~PEM
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgORi5gMnYVJFvwdGy
z5ch39CeQ29iZHMASmRRjVN6oiehRANCAAQDWPJjJdmEdjc7XmeOyc8CqPkbB1GQ
/Lk4TNAR+7nzKwejjSOgbpCCo1IHJuQcf5qDCR88+jeqILCBQ8TDRaco
-----END PRIVATE KEY-----
PEM

  # For "localhost", signed by an authority that is not in CA_PEM.
  UNTRUSTED_CERT_PEM = <<~PEM
-----BEGIN CERTIFICATE-----
MIIBxTCCAWqgAwIBAgIURgvmf51bbafQb5tjKWSUZmd2JF4wCgYIKoZIzj0EAwIw
IjEgMB4GA1UEAwwXQ3liZXJUcmFpbiBVbnRydXN0ZWQgQ0EwIBcNMjYxMjIyMDUw
MTQ0WhgPMjEyNjExMjgwNTAxNDRaMBQxEjAQBgNVBAMMCWxvY2FsaG9zdDBZMBMG
ByqGSM49AgEGCCqGSM49AwEHA0IABO6/4gqV78EpVeBTtq75+c5uqW2CjOUu8KY1
JaipmN82F0eDC3S/Oxoq/QX+7CEmZFZ2yH1dhn8v3Y/SlvyLxrCjgYkwgYYwFAYD
VR0RBA0wC4IJbG9jYWxob3N0MAkGA1UdEwQCMAAwDgYDVR0PAQH/BAQDAgeAMBMG
A1UdJQQMMAoGCCsGAQUFBwMBMB0GA1UdDgQWBBRHA6r51ZiMRamcwIV9hWLQy66w
ZjAfBgNVHSMEGDAWgBRhoNcPEUi7SubfXTwVf2vc/lQdJTAKBggqhkjOPQQDAgNJ
ADBGAiEA8VUEF5myLsOejr91T+9xERiGqLkBeE85KPpsaq1udxcCIQCsLiKSqpf1
b1DMwRi2Fpc/QvggHSQc09sQ3+CHlqZPQg==
-----END CERTIFICATE-----
PEM
  UNTRUSTED_KEY_PEM = <<~PEM
-----BEGIN PRIVATE KEY-----
MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQg7qDCFsibQJuig4p7
v7Zq3KcjFE2xJ2yKACtS31AOpwmhRANCAATuv+IKle/BKVXgU7au+fnObqltgozl
LvCmNSWoqZjfNhdHgwt0vzsaKv0F/uwhJmRWdsh9XYZ/L92P0pb8i8aw
-----END PRIVATE KEY-----
PEM

  # Writes CA_PEM to a file of this process's own and answers its path.
  # @param label [String] the test's name, for the file's
  # @return [String]
  def self.write_ca_file(label)
    path = "/tmp/cybertrain-#{label}-test-ca-#{Process.pid}.pem"
    File.write(path, CA_PEM)
    path
  end
end
