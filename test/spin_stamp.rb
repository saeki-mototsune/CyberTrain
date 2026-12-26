# Cybertrain::SpinStamp: after an incremental build, spin's record of it reads
# as the plain build's, so that `spin run NAME` starts the binary instead of
# compiling it again.
require "cybertrain/test"
require "cybertrain/spin_stamp"

ROOT = "/tmp/cybertrain-spin-stamp-#{Process.pid}"
BIN = "#{ROOT}/build/bin"

def record(mode, inputs)
  system("mkdir -p #{BIN}")
  File.write("#{BIN}/.blog.mode", mode)
  File.write("#{BIN}/.blog.inputs", inputs)
end

test "an incremental build's record becomes the plain build's" do
  record("release --incremental", "/s/spinel /a/bin/blog.rb -I /a --incremental -o /a/build/bin/blog\nfile rb /a/x --incremental -o y.rb\n")
  Cybertrain::SpinStamp.accept_incremental(ROOT, "blog")
  assert_equal "release", File.read("#{BIN}/.blog.mode")
  assert_equal "/s/spinel /a/bin/blog.rb -I /a -o /a/build/bin/blog\nfile rb /a/x --incremental -o y.rb\n", File.read("#{BIN}/.blog.inputs")
end

test "the record of another build is left alone" do
  ["release", "debug", "release --exceptions=abort", "debug --incremental"].each do |mode|
    record(mode, "/s/spinel b.rb --incremental -o b\n")
    Cybertrain::SpinStamp.accept_incremental(ROOT, "blog")
    assert_equal mode, File.read("#{BIN}/.blog.mode")
    assert_equal "/s/spinel b.rb --incremental -o b\n", File.read("#{BIN}/.blog.inputs")
  end
end

test "no record: nothing happens" do
  Cybertrain::SpinStamp.accept_incremental(ROOT, "shop")
  assert !File.exist?("#{BIN}/.shop.mode")
  system("rm -rf #{ROOT}")
end

Cybertrain::Test.run!
