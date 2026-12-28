require "cybertrain/db"
require "cybertrain/test"
require "cybertrain/controller"

# The formats `respond_to` takes, the type of what each answers, and its
# lists (docs/design.md D270); test/controller_formats.rb has the choice of
# the format through the whole stack.
#
# cybertrain/controller links SQLite through FFI, so the snapshot comes from
# the compiled binary (spikes/NOTES.md rule 23).

class FormatReportsController < Cybertrain::Controller
  def controller_path = "articles"

  def every
    respond_to do |format|
      format.js { render plain: "js" }
      format.css { render plain: "css" }
      format.ics { render plain: "ics" }
      format.vcf { render plain: "vcf" }
      format.vtt { render plain: "vtt" }
      format.md { render plain: "md" }
      format.png { render plain: "png" }
      format.jpeg { render plain: "jpeg" }
      format.gif { render plain: "gif" }
      format.bmp { render plain: "bmp" }
      format.tiff { render plain: "tiff" }
      format.svg { render plain: "svg" }
      format.webp { render plain: "webp" }
      format.mpeg { render plain: "mpeg" }
      format.mp3 { render plain: "mp3" }
      format.ogg { render plain: "ogg" }
      format.m4a { render plain: "m4a" }
      format.webm { render plain: "webm" }
      format.mp4 { render plain: "mp4" }
      format.otf { render plain: "otf" }
      format.ttf { render plain: "ttf" }
      format.woff { render plain: "woff" }
      format.woff2 { render plain: "woff2" }
      format.rss { render plain: "rss" }
      format.atom { render plain: "atom" }
      format.yaml { render plain: "yaml" }
      format.pdf { render plain: "pdf" }
      format.zip { render plain: "zip" }
      format.gzip { render plain: "gzip" }
      format.csv { render plain: "csv" }
      format.xml { render plain: "xml" }
      format.text { render plain: "text" }
      format.json { render plain: "json" }
      format.html { render plain: "<b>html" }
      format.turbo_stream { render plain: "<b>stream" }
    end
  end

  def lists
    respond_to do |format|
      format.html { render plain: "html" }
      format.any(:js, :csv) { render plain: "js or csv" }
      format.all(:xml) { render plain: "xml" }
      format.all { render plain: "rest" }
    end
  end

  def json(form)
    respond_to do |format|
      format.json do
        case form
        when "head" then head :no_content
        when "head ok" then head :ok
        when "type" then render plain: "x", content_type: "application/vnd.api+json"
        when "render" then render json: { "a" => 1 }
        when "html" then render html: "<b>"
        when "redirect" then redirect_to "/x"
        when "data" then send_data "a,b", filename: "a.csv", type: "text/csv"
        end
      end
    end
  end

  # What a browser may run a script of.
  def document(form)
    self.content_type = "application/xml" if form == "set before"
    respond_to do |format|
      format.xml { document_body(form) }
      format.svg { document_body(form) }
      format.rss { document_body(form) }
      format.atom { document_body(form) }
    end
  end

  def document_body(form)
    case form
    when "xml" then render xml: "<x/>"
    when "body" then render body: "<x/>"
    when "data" then send_data "<x/>"
    when "own type"
      self.content_type = "image/svg+xml"
      render plain: "<x/>"
    when "typed" then render plain: "<x/>", content_type: :xml
    else render plain: "<script/>"
    end
  end

  rescue_from KeyError, with: :gone

  def broken
    respond_to { |format| format.csv { raise KeyError, "no" } }
  end

  def gone
    render plain: "gone", status: :not_found
  end

  def run_callback(name)
    case name
    when :gone then gone
    end
  end

  def set_before
    response.content_type = "text/csv"
    respond_to { |format| format.json { render plain: "a,b" } }
  end

  def names(form)
    case form
    when "listed" then respond_to :html, :csv
    when "both" then respond_to(:html) { |format| format.html }
    when "none" then respond_to
    when "unknown" then respond_to :html, :api_v1
    when "unknown any" then respond_to { |format| format.any(:html, :api_v1) { render plain: "x" } }
    when "variant" then respond_to { |format| format.html.phone { render plain: "x" } }
    when "variant other" then respond_to { |format| format.csv.tablet { render plain: "x" } }
    end
  end
end

Cybertrain::Views.configure("test/fixtures/views/formats", cache: true)

def reports(path, accept = "")
  headers = { "host" => "example.test" }
  headers["accept"] = accept unless accept.empty?
  request = Cybertrain::Request.new("GET", path, headers, "")
  request.format_extension = path.split(".")[1].to_s # the router's part
  FormatReportsController.new(Cybertrain::Context.new(request))
end

def shown(c)
  "#{c.response.status} #{c.response.content_type.inspect} #{c.response.body.to_s.gsub("\n", "")}"
end

def json(form)
  c = reports("/r.json")
  c.process(:json) { |x| x.json(form) }
  shown(c)
end

def named(form, path)
  c = reports(path)
  c.process(:index) { |x| x.names(form) }
  shown(c)
rescue ArgumentError => e
  e.message
end

test "every registered format is a method, and its answer has its type; plain text never becomes HTML" do
  %w[js css ics vcf vtt md markdown png jpeg gif bmp tiff svg webp mpeg mp3 ogg m4a webm mp4 otf ttf woff woff2 rss atom yaml pdf zip
     gzip csv xml txt json html turbo_stream].each do |ext|
    c = reports("/r.#{ext}")
    c.process(:every) { |x| x.every }
    puts "#{ext}: #{shown(c)}"
  end
  c = reports("/r", "text/vnd.turbo-stream.html")
  c.process(:every) { |x| x.every }
  assert_equal "200 \"text/plain; charset=utf-8\" <b>stream", shown(c)
end

test "format.any and format.all with names, and without" do
  { "html" => "html", "js" => "js or csv", "csv" => "js or csv", "xml" => "xml", "pdf" => "rest" }.each do |ext, body|
    c = reports("/r.#{ext}")
    c.process(:lists) { |x| x.lists }
    assert_equal body, c.response.body
    puts "#{ext}: #{shown(c)}"
  end
end

test "what a format's block says itself goes before the format's type" do
  ["head", "head ok", "type", "render", "html", "redirect", "data"].each { |form| puts "#{form}: #{json(form)}" }
  c = reports("/r.json")
  c.process(:set_before) { |x| x.set_before }
  assert_equal "200 \"text/csv\" a,b", shown(c)
  # Nor does it stay for what a rescue_from answers.
  c = reports("/r.csv")
  c.process(:broken) { |x| x.broken }
  assert_equal "404 \"text/plain; charset=utf-8\" gone", shown(c)
end

test "plain text stays plain in XML and SVG, and what else is rendered there has the format's type" do
  ["plain", "xml", "body", "data", "own type", "typed", "set before"].each do |form|
    types = %w[xml svg rss atom].map do |ext|
      c = reports("/r.#{ext}")
      c.process(:show) { |x| x.document(form) }
      c.response.content_type.to_s
    end
    puts "#{form}: #{types.join(", ")}"
  end
end

test "respond_to with names alone, and what it refuses" do
  ["listed", "both", "none", "unknown", "unknown any", "variant"].each { |form| puts "#{form}: #{named(form, "/r.html")}" }
  puts "variant other: #{named("variant other", "/r.html")}"
  puts "listed csv: #{named("listed", "/r.csv")}"
  message = assert_raises(ArgumentError) { FormatReportsController.respond_to(:json) }
  assert_equal "respond_to :json belongs in the action: respond_to { |format| format.json { render json: ... } }", message
end

Cybertrain::Test.run!
