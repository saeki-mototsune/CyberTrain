require "stringio"
require "cybertrain/core"
require "cybertrain/exact_decimal"
require "cybertrain/test"
require "cybertrain/test/client"

# Cybertrain::Csv.generate: RFC 4180's quoting and line ends, and the text
# a spreadsheet would run as a formula. It loads the whole core, as an
# application does: the core brings the writer, and defines other `<<` and
# `each` methods beside it. SQLite is FFI, so take the snapshot from the
# compiled binary (script/regen-snapshot), not from CRuby (spikes/NOTES.md
# rule 23).

Cybertrain.logger = Cybertrain::Logger.new(StringIO.new)

class CsvExportRow
  attr_reader :path, :visitors

  def initialize(path, visitors)
    @path = path
    @visitors = visitors
  end
end

# An object that is neither text nor a number: what it answers to to_s may
# come from a visitor.
class CsvExportLabel
  def initialize(label)
    @label = label
  end

  def to_s = "#{@label}"
end

class CsvExportsController < Cybertrain::Controller
  def pages
    rows = [CsvExportRow.new("/a,b", 3), CsvExportRow.new("=1+1", -5)]
    csv = Cybertrain::Csv.generate do |out|
      out << ["Page", "Visitors"]
      rows.each { |row| out << [row.path, row.visitors] }
    end
    send_data csv, filename: "pages.csv", type: "text/csv; charset=utf-8"
  end
end

def csv_line(row)
  Cybertrain::Csv.generate { |out| out << row }
end

def csv_raw_line(row)
  Cybertrain::Csv.generate(escape_formulas: false) { |out| out << row }
end

test "every row ends in CRLF" do
  csv = Cybertrain::Csv.generate do |out|
    out << ["Page", "Visitors"]
    out << ["/", 12]
  end
  assert_equal "Page,Visitors\r\n/,12\r\n", csv
end

test "no row is an empty String" do
  csv = Cybertrain::Csv.generate { |out| out }
  assert_equal "", csv
end

test "<< answers the writer, so rows chain" do
  csv = Cybertrain::Csv.generate { |out| out << ["a", "b"] << [1, 2] << ["c", nil] }
  assert_equal "a,b\r\n1,2\r\nc,\r\n", csv
end

test "a comma, a quote, CR or LF puts the field in quotes" do
  assert_equal "\"a,b\",c\r\n", csv_line(["a,b", "c"])
  assert_equal "\"say \"\"hi\"\"\",c\r\n", csv_line(["say \"hi\"", "c"])
  assert_equal "\"a\nb\",\"c\rd\",\"e\r\nf\"\r\n", csv_line(["a\nb", "c\rd", "e\r\nf"])
  assert_equal " a ,b c,日本\r\n", csv_line([" a ", "b c", "日本"])
end

test "a field with bytes that are not UTF-8 is quoted like any other" do
  assert_equal "\"a\xFF\"\"b\",c\r\n".bytes, csv_line(["a\xFF\"b", "c"]).bytes
end

test "each type is written as its text" do
  assert_equal ",word,1,-5,2.5,-0.5,true,false\r\n", csv_line([nil, :word, 1, -5, 2.5, -0.5, true, false])
  assert_equal "2026-12-25,2026-12-25 01:02:03 UTC\r\n", csv_line([Date.new(2026, 12, 25), Time.utc(2026, 12, 25, 1, 2, 3)])
  assert_equal "-3/1,-1+2i,-Infinity,-Infinity\r\n",
               csv_line([Rational(-3, 1), Complex(-1, 2), -Float::INFINITY, BigDecimal("-Infinity")])
  assert_equal "19.99,-19.99\r\n",
               csv_line([Cybertrain::ExactDecimal.cast("19.99", 2), Cybertrain::ExactDecimal.cast("-19.99", 2)])
end

test "a row of one type is written like a mixed one" do
  assert_equal "-1,2\r\n", csv_line([-1, 2])
  assert_equal "-1.5,2.0\r\n", csv_line([-1.5, 2.0])
  assert_equal ",\r\n", csv_line([nil, nil])
end

test "one empty field is not a blank line" do
  assert_equal "\"\"\r\n", csv_line([""])
  assert_equal "\"\"\r\n", csv_line([nil])
  assert_equal ",\r\n", csv_line(["", ""])
end

test "text a spreadsheet would run starts with a quote mark" do
  assert_equal "'=1+1,'+1,'-1,'@SUM(A1)\r\n", csv_line(["=1+1", "+1", "-1", "@SUM(A1)"])
  assert_equal "'＝1,'＋1,'－1,'＠a,a＝1\r\n", csv_line(["＝1", "＋1", "－1", "＠a", "a＝1"])
  assert_equal "'＝1\r\n".b, csv_line(["＝1".b]).b
  assert_equal "\"'\ta\",\"'\ra\",\"'\n=1\"\r\n", csv_line(["\ta", "\ra", "\n=1"])
  assert_equal "\"'=HYPERLINK(\"\"http://a.test\"\",\"\"b\"\")\"\r\n", csv_line(["=HYPERLINK(\"http://a.test\",\"b\")"])
  assert_equal "'=a,x\r\n", csv_line([:"=a", "x"])
  assert_equal "a=1,1-2,a@b.test\r\n", csv_line(["a=1", "1-2", "a@b.test"])
end

test "a field another separator would split goes in quotes" do
  assert_equal "\"a;=1+1\",\"b\t=1\",\"'=1;2\"\r\n", csv_line(["a;=1+1", "b\t=1", "=1;2"])
end

test "an object's text is protected as a String is" do
  assert_equal "'=1+1,a\r\n", csv_line([CsvExportLabel.new("=1+1"), CsvExportLabel.new("a")])
  assert_equal "'=1+1,1\r\n", csv_line([Cybertrain::SafeString.new("=1+1"), 1])
end

test "escape_formulas: false writes the text as given, quoted when it must be" do
  assert_equal "=1+1,-1,-5\r\n", csv_raw_line(["=1+1", "-1", -5])
  assert_equal "\"=a,b\",\"\rc\"\r\n", csv_raw_line(["=a,b", "\rc"])
  assert_equal "＝1,a;=1,b\tc\r\n", csv_raw_line(["＝1", "a;=1", "b\tc"])
end

test "an action sends it as a download" do
  router = Cybertrain::Router.new
  router.get("/pages", "pages") { |ctx| CsvExportsController.new(ctx).process(:pages) { |c| c.pages } }
  res = Cybertrain::Test::Client.new(router).get("/pages")
  assert_equal 200, res.status
  assert_equal "text/csv; charset=utf-8", res.header("Content-Type")
  assert_equal "Page,Visitors\r\n\"/a,b\",3\r\n'=1+1,-5\r\n", res.body
end

Cybertrain::Test.run!
