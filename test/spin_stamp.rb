# Cybertrain::SpinStamp: after an incremental build, spin's record of it reads
# as the plain build's, and a moved application's record names its new directory,
# so that `spin run NAME` starts the binary instead of compiling it again.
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

test "the record of an application built in another directory names this one" do
  here = File.realpath(ROOT)
  record("release", "/s/spinel -I /dep/a -I /a /a/bin/blog.rb -o /a/build/bin/blog\nsource /a/spin.toml\nfile 0 /a/bin/blog.rb\nfile 1 /ab/x.rb\nfile 2 /dep/a/y.rb\n")
  Cybertrain::SpinStamp.accept_moved(ROOT, "blog")
  assert_equal "/s/spinel -I /dep/a -I #{here} #{here}/bin/blog.rb -o #{here}/build/bin/blog\nsource #{here}/spin.toml\nfile 0 #{here}/bin/blog.rb\nfile 1 /ab/x.rb\nfile 2 /dep/a/y.rb\n", File.read("#{BIN}/.blog.inputs")
end

test "a record that names no such binary is left alone" do
  ["", "\n", "/s/spinel b.rb -o b\n", "/s/spinel /a/b.rb -o /a/build/bin/shop\n", "/s/spinel /a/b.rb\n"].each do |text|
    record("release", text)
    Cybertrain::SpinStamp.accept_moved(ROOT, "blog")
    assert_equal text, File.read("#{BIN}/.blog.inputs")
  end
end

test "no record: nothing happens" do
  Cybertrain::SpinStamp.accept_incremental(ROOT, "shop")
  Cybertrain::SpinStamp.accept_moved(ROOT, "shop")
  assert !File.exist?("#{BIN}/.shop.mode")
  system("rm -rf #{ROOT}")
end

Cybertrain::Test.run!
