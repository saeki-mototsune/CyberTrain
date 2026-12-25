# ActionDispatch::SystemTestCase (docs/design.md D179): a small application
# served by the test program's server thread and driven in headless Chrome:
# visit, fill_in, check, choose, select, attach_file, click_on with the
# page it opens, within, the waiting assertions (text appearing late),
# confirm dialogs, a fresh page (cookies) per test, the failure screenshot,
# and the refusals (no such field, two matching links, another driver).
# Needs Chrome or Chromium (CYBERTRAIN_CHROME, or on PATH). Application#boot
# links SQLite through FFI, so this runs compiled only (NOTES rule 23).
require "cybertrain"
require "cybertrain/test_help/all"
require "cybertrain/test/bundle"
require "cybertrain/test/system"

def system_page(title, body)
  "<!DOCTYPE html><html><head><title>#{title}</title></head><body>#{body}</body></html>"
end

FORM_PAGE = system_page("Form", <<~HTML)
  <h1>New note</h1>
  <form action="/form" method="post" enctype="multipart/form-data">
    <label for="note_title">Title</label><input id="note_title" name="note[title]">
    <label>Body <textarea name="note[body]"></textarea></label>
    <input type="text" name="note[tag]" placeholder="Tag">
    <label><input type="checkbox" name="note[published]" value="1"> Published</label>
    <label><input type="checkbox" name="note[pinned]" value="1" checked> Pinned</label>
    <label><input type="radio" name="note[kind]" value="memo"> Memo</label>
    <label><input type="radio" name="note[kind]" value="task"> Task</label>
    <label for="note_category">Category</label>
    <select id="note_category" name="note[category]"><option value="w">Work</option><option value="h">Home</option></select>
    <label for="note_file">File</label><input type="file" id="note_file" name="note[file]">
    <input type="submit" value="Save note">
  </form>
HTML

LINKS_PAGE = system_page("Links", <<~HTML)
  <h1>Links</h1>
  <div id="first"><a href="/next?from=first">Open</a></div>
  <div id="second"><a href="/next?from=second">Open</a></div>
  <a href="/next" id="plain" title="Go on">Next page</a>
  <p id="hidden" style="display:none">Invisible words</p>
  <button type="button" id="ask" onclick="document.getElementById('answer').textContent = confirm('Sure?') ? 'yes' : 'no'">Ask</button>
  <p id="answer"></p>
  <button type="button" onclick="setTimeout(function () { document.getElementById('late').textContent = 'Arrived late' }, 400)">Later</button>
  <p id="late"></p>
  <ul><li class="item">One</li><li class="item">Two</li><li class="item" style="display:none">Three</li></ul>
HTML

class TestSystemController < Cybertrain::Controller
  def controller_path = "pages"

  def form
    render html: Cybertrain::Html.safe(FORM_PAGE)
  end

  def save
    note = params.nested(:note)
    file = note.upload(:file)
    name = file.nil? ? "none" : "#{file.original_filename} #{file.byte_size}"
    text = "title=#{note[:title]} body=#{note[:body]} tag=#{note[:tag]} published=#{note[:published]} " \
           "pinned=#{note[:pinned]} kind=#{note[:kind]} category=#{note[:category]} file=#{name}"
    render html: Cybertrain::Html.safe(system_page("Saved", "<p id=\"saved\">#{Cybertrain::Html.escape(text)}</p>"))
  end

  def links
    render html: Cybertrain::Html.safe(LINKS_PAGE)
  end

  def next_page
    render html: Cybertrain::Html.safe(system_page("Next", "<h1>Next</h1><p>from #{Cybertrain::Html.escape(params[:from].to_s)}</p>"))
  end

  def remember
    cookies[:seen] = "1"
    render html: Cybertrain::Html.safe(system_page("Remember", "<p>remembered</p>"))
  end

  def recall
    render html: Cybertrain::Html.safe(system_page("Recall", "<p>cookie=#{cookies[:seen].to_s.empty? ? "none" : "set"}</p>"))
  end
end

def build_router
  router = Cybertrain::Router.new
  router.add("GET", "/form", "form") { |ctx| TestSystemController.new(ctx).process(:form) { |c| c.form } }
  router.add("POST", "/form", "form") { |ctx| TestSystemController.new(ctx).process(:save) { |c| c.save } }
  router.add("GET", "/links", "links") { |ctx| TestSystemController.new(ctx).process(:links) { |c| c.links } }
  router.add("GET", "/next", "next") { |ctx| TestSystemController.new(ctx).process(:next_page) { |c| c.next_page } }
  router.add("GET", "/remember", "remember") { |ctx| TestSystemController.new(ctx).process(:remember) { |c| c.remember } }
  router.add("GET", "/recall", "recall") { |ctx| TestSystemController.new(ctx).process(:recall) { |c| c.recall } }
  router
end

# Class-form tests as gen's rewrite writes them (each method ends in nil).
class ApplicationSystemTestCase < ActionDispatch::SystemTestCase
  driven_by :selenium, using: :headless_chrome, screen_size: [1024, 768]
end

class NotesTest < ApplicationSystemTestCase
  def test_form
    begin
      visit "/form"
      assert_current_path "/form"
      assert_title "Form"
      fill_in "Title", with: "Hello"
      fill_in "Body", with: "Two\nlines"
      fill_in "Tag", with: "t1"
      fill_in "note_title", with: "Hello there"
      check "Published"
      uncheck "Pinned"
      choose "Task"
      select "Home", from: "Category"
      attach_file "File", "tmp/test_system/upload.txt"
      click_on "Save note"
      assert_current_path "/form"
      assert_text "title=Hello there body=Two\nlines tag=t1 published=1 pinned= kind=task category=h file=upload.txt 5"
      assert_selector "#saved", count: 1
    end
    nil
  end

  def test_links
    begin
      visit "/links"
      assert_selector "li.item", count: 2
      assert_selector "li", text: "Two"
      assert_no_selector "li", text: "Three"
      assert_no_text "Invisible words"
      within("#second") { click_on "Open" }
      assert_text "from second"
      assert_current_path "/next?from=second"
      assert_equal "/next", current_path
      go_back
      assert_current_path "/links"
      click_link "Go on"
      assert_selector "h1", text: "Next"
      visit "http://www.example.com/links"
      click_button "Later"
      assert_text "Arrived late"
      message = accept_confirm { click_on "Ask" }
      assert_equal "Sure?", message
      assert_text "yes"
      message = dismiss_confirm { click_on "Ask" }
      assert_equal "Sure?", message
      assert_selector "#answer", text: "no"
      assert_equal "Links", evaluate_script("document.title")
      execute_script("document.getElementById('answer').textContent = 'scripted'")
      assert_text "scripted"
    end
    nil
  end

  def test_elements
    begin
      visit "/links"
      items = all("li.item")
      assert_equal ["One", "Two"], items.map { |e| e.text }
      assert_equal "li", items[0].tag_name
      assert_equal "item", items[1][:class]
      assert_nil items[1]["data-none"]
      assert_equal "One", first("li.item").text
      second = find("#second")
      assert_equal "Open", second.find("a").text
      assert_equal 1, second.all("a").size
      assert second.has_text?("Open")
      assert has_selector?("li.item", count: 2)
      assert has_no_selector?("li.item", text: "Three")
      assert has_css?("#plain")
      assert has_text?("Next page")
      assert has_no_text?("Invisible words")
      assert has_link?("Next page", href: "/next")
      assert has_no_link?("Nowhere")
      assert has_button?("Ask")
      assert_button "Later"
      assert_link "Go on"
      assert_no_link "Nowhere"
      error = assert_raises(Cybertrain::Test::AmbiguousMatch) { find("li.item") }
      assert_equal "Ambiguous match, found 2 elements matching css \"li.item\"", error
      find_link("Next page").click
      assert_current_path "/next"
      visit "/form"
      title = find_field("Title")
      title.set("Set by element")
      assert_equal "Set by element", title.value
      assert has_field?("Title", with: "Set by element")
      assert has_no_field?("Title", with: "Other")
      assert_field "Tag"
      assert_no_field "Nope"
      assert_checked_field "Pinned"
      assert_unchecked_field "Published"
      find_field("Category").find("option", text: "Home").select_option
      assert_equal "h", find_field("Category").value
      box = find("input[name='note[published]']")
      box.set(true)
      assert box.checked?
      assert_checked_field "Published"
      find_button("Save note").click
      assert_text "title=Set by element"
      assert_text "published=1"
      refresh
      assert_text "title=Set by element"
      go_back
      go_forward
      assert_selector "#saved"
      error = assert_raises(Cybertrain::Test::ElementNotFound) { box.value }
      assert_equal "The element is no longer on the page", error
    end
    nil
  end

  def test_remember
    begin
      visit "/remember"
      visit "/recall"
      assert_text "cookie=set"
    end
    nil
  end

  def test_recall
    begin
      visit "/recall"
      assert_text "cookie=none"
    end
    nil
  end

  def test_missing_field
    begin
      visit "/form"
      fill_in "Nope", with: "x"
    end
    nil
  end

  def test_ambiguous_link
    begin
      visit "/links"
      click_on "Open"
    end
    nil
  end

  def test_failing_assertion
    begin
      visit "/links"
      assert_text "Not on the page"
    end
    nil
  end

  def test_no_confirm
    begin
      visit "/links"
      accept_confirm { click_on "Later" }
    end
    nil
  end
end

# Runs one test the way `cybertrain test` does (setup, the body, teardown)
# and answers its status and message.
def run_system(t, name, &body)
  Cybertrain::Test.current_case_method = name
  Cybertrain::Test.before_case(t)
  Cybertrain::Test.run_body(t) { body.call }
  Cybertrain::Test.after_case(t)
  "#{Cybertrain::Test.last_status} #{Cybertrain::Test.last_message}".strip
end

def make_dir(dir)
  Dir.mkdir(dir) unless File.directory?(dir)
  nil
end

DATABASE = "tmp/test_system/test.sqlite3"
make_dir("tmp")
make_dir("tmp/test_system")
File.write("tmp/test_system/upload.txt", "hello")
ENV["CYBERTRAIN_TEST_DATABASE"] = DATABASE

def system_config
  c = Cybertrain::Config.new
  c.env = "test"
  c.database_path = DATABASE
  c.secret_key_base = "test-system-secret"
  c.views_root = "tmp/test_system/views"
  c.public_root = "tmp/test_system/public"
  c.max_body_bytes = 6_000_000
  c.body_limits = { "/small" => 10 }
  Cybertrain.config = c
  c
end

CONFIG = system_config
APP = Cybertrain::Test::Bundle.boot(build_router, ->(name, args, options) { "/" })
at_exit do
  [DATABASE, "#{DATABASE}-wal", "#{DATABASE}-shm"].each { |f| File.delete(f) if File.exist?(f) }
end

# The status line for a request head announcing `length` bytes, none sent.
def announced(target, length)
  port = Cybertrain::Test::System.base_url.split(":")[2].to_i
  sock = TCPSocket.new("127.0.0.1", port)
  sock.write("POST #{target} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: #{length}\r\n\r\n")
  line = sock.wait_readable(5).nil? ? "no answer" : sock.readpartial(4096).split("\r\n")[0].to_s
  sock.close
  line
end

test "the server has the application's max_body_bytes and body_limits" do
  assert_equal "HTTP/1.1 413 Content Too Large", announced("/small", 11)
  assert_equal "HTTP/1.1 413 Content Too Large", announced("/form", 6_000_001)
end

test "driven_by takes the window size and refuses another browser" do
  assert_equal 1024, Cybertrain::Test::System.width
  assert_equal 768, Cybertrain::Test::System.height
  message = assert_raises(ArgumentError) { ActionDispatch::SystemTestCase.driven_by(:selenium, using: :firefox) }
  assert_equal "driven_by: using: :firefox is not supported; use :headless_chrome or :chrome", message
  message = assert_raises(ArgumentError) { ActionDispatch::SystemTestCase.driven_by(:rack_test) }
  assert_equal "driven_by: unknown driver :rack_test (system tests drive Chrome)", message
  assert_equal 1024, Cybertrain::Test::System.width
end

test "a system test is never transactional" do
  t = NotesTest.new
  assert t.served_test?
  refute ActionDispatch::IntegrationTest.new.served_test?
end

test "fill_in, check, uncheck, choose, select and attach_file fill a form that click_on submits" do
  assert_equal "ok", run_system(NotesTest.new, "test_form") { NotesTest.new.test_form }
end

test "links, within, waiting for text, go_back, confirm dialogs and scripts" do
  t = NotesTest.new
  assert_equal "ok", run_system(t, "test_links") { t.test_links }
end

test "find, all, first and the element they answer; the has_ predicates and field assertions" do
  t = NotesTest.new
  assert_equal "ok", run_system(t, "test_elements") { t.test_elements }
end

test "each test has a page of its own: cookies do not carry over" do
  t = NotesTest.new
  assert_equal "ok", run_system(t, "test_remember") { t.test_remember }
  u = NotesTest.new
  assert_equal "ok", run_system(u, "test_recall") { u.test_recall }
end

test "a locator nothing matches, or two things match, is an error" do
  t = NotesTest.new
  assert_equal "ERR Cybertrain::Test::ElementNotFound: Unable to find field \"Nope\"\n" \
               "[Screenshot Image]: tmp/screenshots/failures_test_missing_field.png",
               run_system(t, "test_missing_field") { t.test_missing_field }
  u = NotesTest.new
  assert_equal "ERR Cybertrain::Test::AmbiguousMatch: Ambiguous match, found 2 elements matching link or button \"Open\"\n" \
               "[Screenshot Image]: tmp/screenshots/failures_test_ambiguous_link.png",
               run_system(u, "test_ambiguous_link") { u.test_ambiguous_link }
  v = NotesTest.new
  assert_equal "ERR Cybertrain::Test::ElementNotFound: Unable to find modal dialog\n" \
               "[Screenshot Image]: tmp/screenshots/failures_test_no_confirm.png",
               run_system(v, "test_no_confirm") { v.test_no_confirm }
end

test "a failed assertion leaves a screenshot of the page" do
  path = "tmp/screenshots/failures_test_failing_assertion.png"
  File.delete(path) if File.exist?(path)
  t = NotesTest.new
  got = run_system(t, "test_failing_assertion") { t.test_failing_assertion }
  assert got.start_with?("FAIL expected to find text \"Not on the page\" in \"Links Open Open Next page Ask")
  assert got.end_with?("\n[Screenshot Image]: #{path}")
  assert File.exist?(path)
  assert File.binread(path).start_with?("\x89PNG".b)
end

Cybertrain::Test.run!
