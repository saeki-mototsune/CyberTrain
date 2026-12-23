require "cybertrain/test"
require "cybertrain/licenses"

# What `./NAME licenses` prints (cybertrain/licenses.rb). CRuby-portable.
Licenses = Cybertrain::Licenses

test "the framework's own text is the repository's LICENSE" do
  assert_equal File.read("LICENSE").strip, Licenses::CYBERTRAIN.strip
end

test "every part has its heading and its text, a static build's libraries last" do
  report = Licenses.all_text(Licenses.section("OpenSSL", "Apache License\n"))
  headings = report.split("\n").select { |line| line.start_with?("== ") }
  assert_equal ["== CyberTrain, spinel-http, spinel-mysql and spinel-telemetry", "== Spinel (the compiler's runtime)",
                "== mruby (parts of Spinel's runtime)", "== Ruby (libraries in Spinel's packages)",
                "== Unicode character data (tables in Spinel's runtime)", "== OpenSSL"], headings
  [Licenses::CYBERTRAIN, Licenses::SPINEL, Licenses::MRUBY, Licenses::RUBY, Licenses::UNICODE].each do |text|
    assert text.size > 1000
    assert_includes report, text.strip
  end
  assert report.end_with?("== OpenSSL\n\nApache License\n\n")
end

Cybertrain::Test.run!
