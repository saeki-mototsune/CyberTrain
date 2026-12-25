# ActionDispatch::SystemTestCase: tests that drive the application in a
# real browser (docs/design.md D179). The booted application is served on
# 127.0.0.1 by a server thread of the test program; Chrome
# (Cybertrain::Test::Browser) visits it, fills in forms, clicks and reads
# the page. The methods are Capybara's names for what a Rails system test
# writes most (visit, fill_in, click_on, assert_text, assert_selector,
# within, accept_confirm, take_screenshot, ...), each implemented as a
# small JavaScript function evaluated in the page.
#
# `cybertrain test` runs the files of test/system/ only when they are named
# (`cybertrain test test/system`), as `bin/rails test` leaves them to
# `bin/rails test:system`.
require "securerandom"
require "cybertrain/test"
require "cybertrain/test/client"
require "cybertrain/test/test_case"
require "cybertrain/test/browser"

module Cybertrain
  module Test
    # The settings and the server of system tests.
    # @api public
    module System
      # The `using:` values of driven_by that are Chrome.
      CHROME_USES = [:headless_chrome, :chrome].freeze
      # The drivers driven_by accepts: they all mean the framework's own
      # Chrome driver.
      DRIVERS = [:selenium, :cuprite, :chrome].freeze
      # Where screenshots are written (Rails' tmp/screenshots).
      SCREENSHOTS = "tmp/screenshots".freeze

      @wait_time = 2.0
      @width = 1400
      @height = 1400
      @server = nil
      @base_url = ""

      # How long finders and assertions wait for the page to match
      # (Capybara.default_max_wait_time), in seconds; 2.0 unless set.
      # @return [Float]
      # @api public
      def self.wait_time = @wait_time

      # @param seconds [Float, Integer]
      # @api public
      def self.wait_time=(seconds)
        @wait_time = seconds.to_f
      end

      # The window's width and height in CSS pixels.
      def self.width = @width
      def self.height = @height

      # driven_by's settings.
      # @api private
      def self.drive(driver, using, width, height)
        unless DRIVERS.include?(driver)
          raise ArgumentError, "driven_by: unknown driver #{driver.inspect} (system tests drive Chrome)"
        end
        unless CHROME_USES.include?(using)
          raise ArgumentError, "driven_by: using: #{using.inspect} is not supported; use :headless_chrome or :chrome"
        end
        raise ArgumentError, "driven_by: screen_size must be positive" if width < 1 || height < 1

        @width = width
        @height = height
        Cybertrain::Test::Browser.headless = using == :headless_chrome
        nil
      end

      # "http://127.0.0.1:<port>": the server of the booted application,
      # started on first use and stopped at exit.
      # @return [String]
      # @raise [RuntimeError] when no application was booted
      # @api private
      def self.base_url
        return @base_url unless @base_url.empty?

        app = Cybertrain::Test.app
        if app.nil?
          message = Cybertrain::Test::NO_APP
          raise message
        end
        handler = Cybertrain::ContextHandler.new(app.stack)
        quiet = Cybertrain::Logger.new(nil, :error)
        server = Cybertrain::Server.new(handler, host: "127.0.0.1", port: 0,
                                                 max_body_bytes: app.config.max_body_bytes,
                                                 body_limits: app.config.body_limits, logger: quiet)
        server.start
        @server = server
        @base_url = "http://127.0.0.1:#{server.port}"
        at_exit { Cybertrain::Test::System.stop_server }
        @base_url
      end

      # @api private
      def self.stop_server
        s = @server
        @server = nil
        @base_url = ""
        s&.stop
        nil
      end

      # The functions every page command runs with (CT.run).
      JS = <<~'JS'.freeze
        var CT = (function () {
          function norm(s) { return String(s == null ? '' : s).replace(/\s+/g, ' ').trim(); }
          function visible(el) {
            if (!el || !el.isConnected) return false;
            // an option shows when its select box does, as in Capybara
            if (el.tagName === 'OPTION' || el.tagName === 'OPTGROUP') return visible(el.closest('select'));
            var st = getComputedStyle(el);
            if (st.visibility === 'hidden' || st.display === 'none') return false;
            return el.getClientRects().length > 0;
          }
          function root(scopes) {
            var r = document;
            for (var i = 0; i < scopes.length; i++) {
              var all = r.querySelectorAll(scopes[i]), n = null;
              for (var k = 0; k < all.length; k++) { if (visible(all[k])) { n = all[k]; break; } }
              if (!n) return null;
              r = n;
            }
            return r;
          }
          function list(r, css) { return Array.prototype.slice.call(r.querySelectorAll(css)); }
          function labels(el) {
            var out = [];
            if (el.id) list(document, 'label[for="' + CSS.escape(el.id) + '"]').forEach(function (l) { out.push(l.innerText); });
            var p = el.closest('label');
            if (p) out.push(p.innerText);
            return out;
          }
          function texts(el) {
            var out = [el.innerText || el.value || ''];
            list(el, 'img[alt]').forEach(function (i) { out.push(i.getAttribute('alt')); });
            return out;
          }
          // The candidates matching loc: an exact id, name or placeholder (or
          // title), else an exact label or text, else a partial one.
          function pick(cands, loc, exactKeys, textKeys) {
            var l = norm(loc), byId = [], exact = [], part = [];
            cands.forEach(function (el) {
              if (exactKeys(el).some(function (k) { return k != null && k === loc; })) { byId.push(el); return; }
              var ts = textKeys(el).map(norm);
              if (ts.some(function (t) { return t === l; })) exact.push(el);
              else if (l !== '' && ts.some(function (t) { return t.indexOf(l) >= 0; })) part.push(el);
            });
            return byId.length ? byId : (exact.length ? exact : part);
          }
          function one(found, what, loc) {
            if (found.length === 0) return 'none:Unable to find ' + what + ' ' + JSON.stringify(loc);
            if (found.length > 1) return 'many:Ambiguous match, found ' + found.length + ' elements matching ' + what + ' ' + JSON.stringify(loc);
            return found[0];
          }
          function enabled(el) { return !el.disabled; }
          var FIELD = 'input:not([type=hidden]):not([type=submit]):not([type=button]):not([type=reset]):not([type=image])' +
                      ':not([type=checkbox]):not([type=radio]):not([type=file]), textarea';
          function fields(r, css, what, loc, mustSee) {
            var cands = list(r, css).filter(function (el) { return enabled(el) && (!mustSee || visible(el)); });
            return one(pick(cands, loc, function (el) { return [el.id, el.getAttribute('name'), el.getAttribute('placeholder')]; }, labels), what, loc);
          }
          function buttons(r, loc) {
            var cands = list(r, 'button, input[type=submit], input[type=button], input[type=reset], input[type=image]')
              .filter(function (el) { return enabled(el) && visible(el); });
            return pick(cands, loc, function (el) { return [el.id, el.getAttribute('name'), el.getAttribute('title')]; },
                        function (el) { return texts(el).concat([el.getAttribute('value'), el.getAttribute('alt')]); });
          }
          function links(r, loc) {
            var cands = list(r, 'a[href]').filter(visible);
            return pick(cands, loc, function (el) { return [el.id, el.getAttribute('title')]; }, texts);
          }
          function setValue(el, value) {
            var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
            el.focus();
            Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, value);
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          }
          function toggle(el, want) { if (el.checked !== want) el.click(); }
          // Elements handed to Ruby (Element) carry data-cybertrain-el, a
          // number unique on the page.
          function mark(els) {
            var ids = [];
            els.forEach(function (el) {
              var id = el.getAttribute('data-cybertrain-el');
              if (!id) {
                window.__ctSeq = (window.__ctSeq || 0) + 1;
                id = String(window.__ctSeq);
                el.setAttribute('data-cybertrain-el', id);
              }
              ids.push(id);
            });
            return 'ok' + ids.join(',');
          }
          function hasText(el, want) { return want === '' || norm(el.innerText || '').indexOf(want) >= 0; }
          // value '' or '=<text>': the field's value must be text.
          function withValue(els, value) {
            if (value === '') return els;
            var want = value.slice(1);
            return els.filter(function (el) { return el.value === want; });
          }
          var ANY_FIELD = 'input:not([type=hidden]):not([type=submit]):not([type=button]):not([type=reset]):not([type=image]), ' +
                          'textarea, select';
          function el(op, id, value) {
            var e = document.querySelector('[data-cybertrain-el="' + id + '"]');
            if (!e) return 'stale:The element is no longer on the page';
            switch (op) {
              case 'text': return 'ok' + norm(e.innerText || '');
              case 'value': return 'ok' + (e.value == null ? '' : String(e.value));
              case 'attr': { var a = e.getAttribute(value); return a == null ? 'nil' : 'ok' + a; }
              case 'tag': return 'ok' + e.tagName.toLowerCase();
              case 'visible': return 'ok' + visible(e);
              case 'checked': return 'ok' + !!e.checked;
              case 'selected': return 'ok' + !!e.selected;
              case 'disabled': return 'ok' + !!e.disabled;
              case 'click': e.scrollIntoView({ block: 'center' }); e.click(); return 'ok';
              case 'set':
                if (e.type === 'checkbox' || e.type === 'radio') toggle(e, value === 'true'); else setValue(e, value);
                return 'ok';
              case 'select_option': {
                var sel = e.closest('select');
                if (!sel) return 'error:select_option on an element that is not an option';
                if (!sel.multiple) sel.value = e.value; else e.selected = true;
                sel.dispatchEvent(new Event('input', { bubbles: true }));
                sel.dispatchEvent(new Event('change', { bubbles: true }));
                return 'ok';
              }
            }
            return 'error:unknown element operation ' + op;
          }
          function run(op, scopes, loc, value) {
            var r = root(scopes);
            if (!r) return 'none:Unable to find the element of within ' + JSON.stringify(scopes[scopes.length - 1]);
            var el;
            switch (op) {
              case 'fill':
                el = fields(r, FIELD, 'field', loc, true);
                if (typeof el === 'string') return el;
                setValue(el, value);
                return 'ok';
              case 'check': case 'uncheck':
                el = fields(r, 'input[type=checkbox]', 'checkbox', loc, false);
                if (typeof el === 'string') return el;
                toggle(el, op === 'check');
                return 'ok';
              case 'choose':
                el = fields(r, 'input[type=radio]', 'radio button', loc, false);
                if (typeof el === 'string') return el;
                toggle(el, true);
                return 'ok';
              case 'select': {
                var sels = loc === '' ? list(r, 'select').filter(enabled) : null;
                if (sels === null) {
                  el = fields(r, 'select', 'select box', loc, true);
                  if (typeof el === 'string') return el;
                  sels = [el];
                }
                var opts = [];
                sels.forEach(function (s) { list(s, 'option').forEach(function (o) { opts.push(o); }); });
                var o = one(pick(opts, value, function (o) { return []; }, function (o) { return [o.text]; }), 'option', value);
                if (typeof o === 'string') return o;
                var sel = o.closest('select');
                if (!sel.multiple) sel.value = o.value; else o.selected = true;
                sel.dispatchEvent(new Event('input', { bubbles: true }));
                sel.dispatchEvent(new Event('change', { bubbles: true }));
                return 'ok';
              }
              case 'attach':
                el = fields(r, 'input[type=file]', 'file field', loc, false);
                if (typeof el === 'string') return el;
                list(document, '[data-cybertrain-upload]').forEach(function (e) { e.removeAttribute('data-cybertrain-upload'); });
                el.setAttribute('data-cybertrain-upload', '1');
                return 'ok';
              case 'click_link': case 'click_button': case 'click_on': {
                var found = op === 'click_link' ? links(r, loc) : (op === 'click_button' ? buttons(r, loc) : links(r, loc).concat(buttons(r, loc)));
                var what = op === 'click_link' ? 'link' : (op === 'click_button' ? 'button' : 'link or button');
                el = one(found, what, loc);
                if (typeof el === 'string') return el;
                el.scrollIntoView({ block: 'center' });
                el.click();
                return 'ok';
              }
              case 'text':
                return 'ok' + norm(r === document ? document.body.innerText : r.innerText);
              case 'count': {
                var want = norm(value), n = 0;
                list(r, loc).forEach(function (e) { if (visible(e) && (want === '' || norm(e.innerText).indexOf(want) >= 0)) n++; });
                return 'ok' + n;
              }
              case 'find':
                return mark(list(r, loc).filter(function (e) { return visible(e) && hasText(e, norm(value)); }));
              case 'find_field': {
                var fs = list(r, ANY_FIELD).filter(visible);
                return mark(withValue(pick(fs, loc, function (e) { return [e.id, e.getAttribute('name'), e.getAttribute('placeholder')]; }, labels), value));
              }
              case 'checked_field': case 'unchecked_field': {
                var boxes = list(r, 'input[type=checkbox], input[type=radio]');
                var found = loc === '' ? boxes : pick(boxes, loc, function (e) { return [e.id, e.getAttribute('name')]; }, labels);
                return mark(found.filter(function (e) { return e.checked === (op === 'checked_field'); }));
              }
              case 'find_button': return mark(buttons(r, loc));
              case 'find_link': return mark(links(r, loc).filter(function (e) { return value === '' || e.getAttribute('href') === value; }));
              case 'url': return 'ok' + location.href;
              case 'title': return 'ok' + document.title;
            }
            return 'error:unknown operation ' + op;
          }
          return { run: run, el: el };
        })();
      JS
    end
  end
end

module ActionDispatch
  # Rails' base class for system tests: the application in Chrome.
  #
  # Each test gets a fresh page (its own cookies) in one Chrome started on
  # the first visit; the application is served on 127.0.0.1 by a thread of
  # the test program, so the test and the page share the test database
  # (a system test never runs in a rolled-back transaction). Finders and
  # assertions wait up to {Cybertrain::Test::System.wait_time} (2 s) for the
  # page to match, as Capybara does. A failed test leaves a screenshot in
  # tmp/screenshots/ and names it under the failure.
  #
  # JavaScript dialogs (confirm, alert, prompt) are accepted unless a
  # {#dismiss_confirm} block says otherwise.
  # @example test/system/articles_test.rb
  #   require "application_system_test_case"
  #
  #   class ArticlesTest < ApplicationSystemTestCase
  #     test "creating an article" do
  #       visit articles_path
  #       click_on "New article"
  #       fill_in "Title", with: "Hello"
  #       click_on "Create Article"
  #       assert_text "Article was successfully created"
  #     end
  #   end
  # @api public
  class SystemTestCase < ActiveSupport::TestCase
    # Chooses the browser: every driver means the framework's Chrome
    # driver; `using: :headless_chrome` (the default) or `:chrome` (a
    # visible window); screen_size the window's [width, height].
    # @param driver [Symbol] :selenium, :cuprite or :chrome
    # @param using [Symbol]
    # @param screen_size [Array<Integer>]
    # @return [nil]
    # @raise [ArgumentError] for another driver or browser
    # @api public
    def self.driven_by(driver, using: :headless_chrome, screen_size: [1400, 1400])
      Cybertrain::Test::System.drive(driver, using, screen_size[0].to_i, screen_size[1].to_i)
    end

    def initialize
      @system_context = ""
      @system_session = ""
      @system_scopes = Array.new(0) { "" }
    end

    # @api private
    def served_test? = true

    # Closes the test's page; after a failure, first saves a screenshot
    # and names it under the failure. An override calls `super` last.
    # @api public
    def teardown
      unless @system_session.empty?
        status = Cybertrain::Test.last_status
        unless status == "ok" || status == ""
          begin
            path = system_screenshot("failures_#{system_case_name}", false)
            Cybertrain::Test.add_case_note("[Screenshot Image]: #{path}")
          rescue Cybertrain::Test::BrowserError
            nil
          end
        end
        Cybertrain::Test::Browser.close_page(@system_context, @system_session)
        @system_context = ""
        @system_session = ""
      end
      super
    end

    # The test itself: Capybara's `page`, for `page.accept_confirm` and
    # the like.
    # @return [SystemTestCase]
    # @api public
    def page = self

    # Opens a path (or a URL of the application, by its path) in the
    # page, and waits for it to load.
    # @param target [String]
    # @return [nil]
    # @api public
    def visit(target)
      path = Cybertrain::Test::Client.local_target(target.to_s)
      path = "/#{path}" unless path.start_with?("/") || !path.index("://").nil?
      url = path.index("://").nil? ? "#{Cybertrain::Test::System.base_url}#{path}" : path
      session = system_page
      Cybertrain::Test::Browser.navigate(session, url, 30.0)
      nil
    end

    # The path of the page's URL (without the query).
    # @return [String]
    # @api public
    def current_path
      url = current_url
      rest = url.index("://").nil? ? url : url[(url.index("://").to_i + 3)..].to_s
      slash = rest.index("/")
      path = slash.nil? ? "/" : rest[slash..].to_s
      path = path[0, path.index("?").to_i] unless path.index("?").nil?
      path = path[0, path.index("#").to_i] unless path.index("#").nil?
      path
    end

    # The page's URL.
    # @return [String]
    # @api public
    def current_url
      system_run("url", "", "").delete_prefix("ok")
    end

    # Goes back in the page's history.
    # @return [nil]
    # @api public
    def go_back
      system_navigation { Cybertrain::Test::Browser.evaluate(system_page, "history.back(), ''") }
    end

    # Types `with` into the field labelled, named, id'd or placeholdered
    # `locator`.
    # @param locator [String]
    # @param with [String]
    # @return [nil]
    # @api public
    def fill_in(locator, with:)
      system_act("fill", locator.to_s, with.to_s)
      nil
    end

    # Ticks the checkbox `locator` (label, name or id).
    # @return [nil]
    # @api public
    def check(locator)
      system_act("check", locator.to_s, "")
      nil
    end

    # Unticks the checkbox `locator`.
    # @return [nil]
    # @api public
    def uncheck(locator)
      system_act("uncheck", locator.to_s, "")
      nil
    end

    # Chooses the radio button `locator`.
    # @return [nil]
    # @api public
    def choose(locator)
      system_act("choose", locator.to_s, "")
      nil
    end

    # Selects the option `value` (its text) of the select box `from` (its
    # label, name or id; any select box when not given).
    # @param value [String]
    # @param from [String]
    # @return [nil]
    # @api public
    def select(value, from: "")
      system_act("select", from.to_s, value.to_s)
      nil
    end

    # Gives the file field `locator` the file at path.
    # @param locator [String]
    # @param path [String]
    # @return [nil]
    # @raise [ArgumentError] when there is no file at path
    # @api public
    def attach_file(locator, path)
      file = File.expand_path(path.to_s)
      raise ArgumentError, "attach_file: no file at #{path}" unless File.file?(file)

      system_act("attach", locator.to_s, "")
      Cybertrain::Test::Browser.set_files(system_page, [file])
      nil
    end

    # Clicks the link or button `locator` (its text, id, title or value)
    # and waits for the page it opens.
    # @return [nil]
    # @api public
    def click_on(locator)
      system_click("click_on", locator.to_s)
    end

    # Clicks the link `locator`.
    # @return [nil]
    # @api public
    def click_link(locator)
      system_click("click_link", locator.to_s)
    end

    # Clicks the button `locator`.
    # @return [nil]
    # @api public
    def click_button(locator)
      system_click("click_button", locator.to_s)
    end

    # Runs the block with every finder and assertion inside the first
    # visible element matching the CSS selector.
    # @param selector [String]
    # @return [nil]
    # @api public
    def within(selector)
      @system_scopes << selector.to_s
      begin
        yield
      ensure
        @system_scopes.pop
      end
      nil
    end

    # Passes when the page (or the within element) shows text, waiting up
    # to the wait time.
    # @param text [String]
    # @return [nil]
    # @api public
    def assert_text(text)
      want = Cybertrain::Test::System.normalize(text.to_s)
      shown = system_until { |t| t.include?(want) }
      Cybertrain::Test.count_assertion
      return nil if shown.include?(want)

      Cybertrain::Test.fail_with("expected to find text #{want.inspect} in #{Cybertrain::Test::System.excerpt(shown).inspect}")
    end

    # Passes when the page does not show text (waiting for it to go).
    # @param text [String]
    # @return [nil]
    # @api public
    def assert_no_text(text)
      want = Cybertrain::Test::System.normalize(text.to_s)
      shown = system_until { |t| !t.include?(want) }
      Cybertrain::Test.count_assertion
      return nil unless shown.include?(want)

      Cybertrain::Test.fail_with("expected not to find text #{want.inspect} in #{Cybertrain::Test::System.excerpt(shown).inspect}")
    end

    # Passes when the page has visible elements matching the CSS selector:
    # `count:` of them exactly (any number from 1 when not given), with
    # `text:` in them when given.
    # @param selector [String]
    # @param text [String]
    # @param count [Integer]
    # @return [nil]
    # @api public
    def assert_selector(selector, text: "", count: -1)
      n = system_count_until(selector.to_s, text.to_s) { |k| count.negative? ? k.positive? : k == count }
      Cybertrain::Test.count_assertion
      return nil if count.negative? ? n.positive? : n == count

      want = count.negative? ? "" : " #{count} #{count == 1 ? "time" : "times"}"
      Cybertrain::Test.fail_with("expected to find css #{selector.to_s.inspect}#{system_text_part(text.to_s)}#{want}, found #{n}")
    end

    # Passes when no visible element matches the selector (with `text:`).
    # @param selector [String]
    # @param text [String]
    # @return [nil]
    # @api public
    def assert_no_selector(selector, text: "")
      n = system_count_until(selector.to_s, text.to_s, &:zero?)
      Cybertrain::Test.count_assertion
      return nil if n.zero?

      Cybertrain::Test.fail_with("expected not to find css #{selector.to_s.inspect}#{system_text_part(text.to_s)}, found #{n}")
    end

    # Passes when the page's path (with its query when `path` has one) is
    # `path`, waiting for a navigation to get there.
    # @param path [String]
    # @return [nil]
    # @api public
    def assert_current_path(path)
      want = Cybertrain::Test::Client.local_target(path.to_s)
      got = system_poll(want) { system_path_like(want) }
      Cybertrain::Test.count_assertion
      return nil if got == want

      Cybertrain::Test.fail_with("expected #{got.inspect} to equal #{want.inspect}")
    end

    # Passes when the page's title is `title`.
    # @param title [String]
    # @return [nil]
    # @api public
    def assert_title(title)
      want = title.to_s
      got = system_poll(want) { system_run("title", "", "").delete_prefix("ok") }
      Cybertrain::Test.count_assertion
      return nil if got == want

      Cybertrain::Test.fail_with("expected title #{want.inspect}, got #{got.inspect}")
    end

    # Runs the block, accepting the confirm dialog it opens; answers the
    # dialog's message.
    # @return [String]
    # @raise [Cybertrain::Test::ElementNotFound] when no dialog opened
    # @api public
    def accept_confirm
      system_dialog(true) { yield }
    end

    # Runs the block, accepting the alert it opens; answers its message.
    # @return [String]
    # @api public
    def accept_alert
      system_dialog(true) { yield }
    end

    # Runs the block, dismissing the confirm dialog it opens; answers the
    # dialog's message.
    # @return [String]
    # @api public
    def dismiss_confirm
      system_dialog(false) { yield }
    end

    # Runs JavaScript in the page.
    # @param script [String]
    # @return [nil]
    # @api public
    def execute_script(script)
      Cybertrain::Test::Browser.evaluate(system_page, "(function () { #{script}\n})(), ''")
      nil
    end

    # Runs a JavaScript expression in the page and answers its value as a
    # String (`String(value)`; Capybara answers the native value).
    # @param script [String]
    # @return [String]
    # @api public
    def evaluate_script(script)
      Cybertrain::Test::Browser.evaluate(system_page, "String(#{script})")
    end

    # Saves a PNG of the window to tmp/screenshots/<name>.png and answers
    # its path; name defaults to the test's.
    # @param name [String]
    # @return [String]
    # @api public
    def take_screenshot(name = "")
      system_screenshot(name.empty? ? system_case_name : name, false)
    end

    # Goes forward in the page's history.
    # @return [nil]
    # @api public
    def go_forward
      system_navigation { Cybertrain::Test::Browser.evaluate(system_page, "history.forward(), ''") }
    end

    # Loads the page again.
    # @return [nil]
    # @api public
    def refresh
      system_navigation { Cybertrain::Test::Browser.evaluate(system_page, "location.reload(), ''") }
    end

    # The one visible element matching the CSS selector (with `text:` in
    # it), waiting up to the wait time for it to appear.
    # @param selector [String]
    # @param text [String]
    # @return [Cybertrain::Test::Element]
    # @raise [Cybertrain::Test::ElementNotFound] when none appears
    # @raise [Cybertrain::Test::AmbiguousMatch] when more than one matches
    # @api public
    def find(selector, text: "")
      system_one(system_ids("find", selector.to_s, text.to_s, ""), "css #{selector.to_s.inspect}#{system_text_part(text.to_s)}")
    end

    # The first visible element matching the selector, waiting for one.
    # @param selector [String]
    # @param text [String]
    # @return [Cybertrain::Test::Element]
    # @raise [Cybertrain::Test::ElementNotFound] when none appears
    # @api public
    def first(selector, text: "")
      ids = system_ids("find", selector.to_s, text.to_s, "")
      if ids.empty?
        raise Cybertrain::Test::ElementNotFound, "Unable to find css #{selector.to_s.inspect}#{system_text_part(text.to_s)}"
      end

      Cybertrain::Test::Element.new(self, ids[0])
    end

    # Every visible element matching the selector, in page order, after
    # waiting up to the wait time for at least one (as Capybara 3's `all`).
    # @param selector [String]
    # @param text [String]
    # @return [Array<Cybertrain::Test::Element>]
    # @api public
    def all(selector, text: "")
      system_elements(system_ids("find", selector.to_s, text.to_s, ""))
    end

    # The field (text input, textarea or select) labelled, named, id'd or
    # placeholdered `locator`; `with:` its value.
    # @param locator [String]
    # @param with [String, nil]
    # @return [Cybertrain::Test::Element]
    # @raise [Cybertrain::Test::ElementNotFound], [Cybertrain::Test::AmbiguousMatch]
    # @api public
    def find_field(locator, with: nil)
      ids = system_ids("find_field", locator.to_s, system_with(with), "")
      system_one(ids, "field #{locator.to_s.inspect}#{system_with_part(with)}")
    end

    # The button `locator` (its text, id, name, title or value).
    # @param locator [String]
    # @return [Cybertrain::Test::Element]
    # @api public
    def find_button(locator)
      system_one(system_ids("find_button", locator.to_s, "", ""), "button #{locator.to_s.inspect}")
    end

    # The link `locator` (its text, id or title).
    # @param locator [String]
    # @return [Cybertrain::Test::Element]
    # @api public
    def find_link(locator)
      system_one(system_ids("find_link", locator.to_s, "", ""), "link #{locator.to_s.inspect}")
    end

    # Whether the page has visible elements matching the selector (count:
    # of them exactly, when given), waiting up to the wait time for them.
    # @param selector [String]
    # @param text [String]
    # @param count [Integer]
    # @return [Boolean]
    # @api public
    def has_selector?(selector, text: "", count: -1)
      n = system_count_until(selector.to_s, text.to_s) { |k| count.negative? ? k.positive? : k == count }
      count.negative? ? n.positive? : n == count
    end

    # Whether no visible element matches the selector, waiting for them
    # to go.
    # @param selector [String]
    # @param text [String]
    # @return [Boolean]
    # @api public
    def has_no_selector?(selector, text: "")
      system_count_until(selector.to_s, text.to_s, &:zero?).zero?
    end

    # {#has_selector?}, Capybara's name for CSS.
    # @return [Boolean]
    # @api public
    def has_css?(selector, text: "", count: -1) = has_selector?(selector, text: text, count: count)

    # {#has_no_selector?}.
    # @return [Boolean]
    # @api public
    def has_no_css?(selector, text: "") = has_no_selector?(selector, text: text)

    # Whether the page (or the within element) shows text, waiting for it.
    # @param text [String]
    # @return [Boolean]
    # @api public
    def has_text?(text)
      want = Cybertrain::Test::System.normalize(text.to_s)
      system_until { |t| t.include?(want) }.include?(want)
    end

    # Whether the page does not show text, waiting for it to go.
    # @param text [String]
    # @return [Boolean]
    # @api public
    def has_no_text?(text)
      want = Cybertrain::Test::System.normalize(text.to_s)
      !system_until { |t| !t.include?(want) }.include?(want)
    end

    # {#has_text?}.
    # @return [Boolean]
    # @api public
    def has_content?(text) = has_text?(text)

    # {#has_no_text?}.
    # @return [Boolean]
    # @api public
    def has_no_content?(text) = has_no_text?(text)

    # Whether the page has the field `locator` (with the value `with:`).
    # @return [Boolean]
    # @api public
    def has_field?(locator, with: nil) = !system_ids("find_field", locator.to_s, system_with(with), "").empty?

    # Whether the page has no field `locator` (with the value `with:`),
    # waiting for it to go.
    # @return [Boolean]
    # @api public
    def has_no_field?(locator, with: nil) = system_gone("find_field", locator.to_s, system_with(with))

    # Whether the page has the button `locator`.
    # @return [Boolean]
    # @api public
    def has_button?(locator) = !system_ids("find_button", locator.to_s, "", "").empty?

    # Whether the page has no button `locator`.
    # @return [Boolean]
    # @api public
    def has_no_button?(locator) = system_gone("find_button", locator.to_s, "")

    # Whether the page has the link `locator` (to `href:`, when given).
    # @return [Boolean]
    # @api public
    def has_link?(locator, href: "") = !system_ids("find_link", locator.to_s, href.to_s, "").empty?

    # Whether the page has no link `locator`.
    # @return [Boolean]
    # @api public
    def has_no_link?(locator, href: "") = system_gone("find_link", locator.to_s, href.to_s)

    # Whether the checkbox or radio button `locator` is there and ticked.
    # @return [Boolean]
    # @api public
    def has_checked_field?(locator) = !system_ids("checked_field", locator.to_s, "", "").empty?

    # Whether the checkbox or radio button `locator` is there and not ticked.
    # @return [Boolean]
    # @api public
    def has_unchecked_field?(locator) = !system_ids("unchecked_field", locator.to_s, "", "").empty?

    # Passes when the page has the field `locator` (with the value `with:`).
    # @param locator [String]
    # @param with [String, nil]
    # @return [nil]
    # @api public
    def assert_field(locator, with: nil)
      system_assert(has_field?(locator, with: with), "expected to find field #{locator.to_s.inspect}#{system_with_part(with)}")
    end

    # Passes when the page has no field `locator` (with the value `with:`).
    # @return [nil]
    # @api public
    def assert_no_field(locator, with: nil)
      system_assert(has_no_field?(locator, with: with), "expected not to find field #{locator.to_s.inspect}#{system_with_part(with)}")
    end

    # Passes when the page has the button `locator`.
    # @return [nil]
    # @api public
    def assert_button(locator)
      system_assert(has_button?(locator), "expected to find button #{locator.to_s.inspect}")
    end

    # Passes when the page has no button `locator`.
    # @return [nil]
    # @api public
    def assert_no_button(locator)
      system_assert(has_no_button?(locator), "expected not to find button #{locator.to_s.inspect}")
    end

    # Passes when the page has the link `locator` (to `href:`).
    # @return [nil]
    # @api public
    def assert_link(locator, href: "")
      system_assert(has_link?(locator, href: href), "expected to find link #{locator.to_s.inspect}#{href.to_s.empty? ? "" : " with href #{href.to_s.inspect}"}")
    end

    # Passes when the page has no link `locator`.
    # @return [nil]
    # @api public
    def assert_no_link(locator, href: "")
      system_assert(has_no_link?(locator, href: href), "expected not to find link #{locator.to_s.inspect}")
    end

    # Passes when the checkbox or radio button `locator` is ticked.
    # @return [nil]
    # @api public
    def assert_checked_field(locator)
      system_assert(has_checked_field?(locator), "expected to find checked field #{locator.to_s.inspect}")
    end

    # Passes when the checkbox or radio button `locator` is not ticked.
    # @return [nil]
    # @api public
    def assert_unchecked_field(locator)
      system_assert(has_unchecked_field?(locator), "expected to find unchecked field #{locator.to_s.inspect}")
    end

    # ---- the machinery ----

    # The test's page (opened on first use) by its session id.
    # @api private
    def system_page
      if @system_session.empty?
        ids = Cybertrain::Test::Browser.open_page(Cybertrain::Test::System.width, Cybertrain::Test::System.height)
        @system_context = ids[0]
        @system_session = ids[2]
      end
      @system_session
    end

    # CT.run(op, scopes, loc, value) in the page.
    # @api private
    def system_run(op, loc, value)
      system_run_in(op, loc, value, "")
    end

    # CT.run with one more scope after the within ones (an Element's own
    # selector for its find and all; "" for none).
    # @api private
    def system_run_in(op, loc, value, extra)
      b = Cybertrain::Test::Browser
      scopes = Array.new(0) { "" }
      @system_scopes.each { |s| scopes << b.js(s) }
      scopes << b.js(extra) unless extra.empty?
      expr = "#{Cybertrain::Test::System::JS}\nCT.run(#{b.js(op)}, [#{scopes.join(",")}], #{b.js(loc)}, #{b.js(value)})"
      b.evaluate(system_page, expr)
    end

    # CT.el(op, id, value) on an Element of the page: "ok..." or "nil";
    # raises for an element gone from the page.
    # @api private
    def system_el(op, id, value)
      b = Cybertrain::Test::Browser
      got = b.evaluate(system_page, "#{Cybertrain::Test::System::JS}\nCT.el(#{b.js(op)}, #{b.js(id)}, #{b.js(value)})")
      raise Cybertrain::Test::ElementNotFound, got.delete_prefix("stale:") if got.start_with?("stale:")
      raise Cybertrain::Test::BrowserError, got.delete_prefix("error:") if got.start_with?("error:")

      got
    end

    # The ids of the elements an op finds, read again until there is one
    # or the wait time ends.
    # @api private
    def system_ids(op, loc, value, extra)
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = system_run_in(op, loc, value, extra)
        raise Cybertrain::Test::ElementNotFound, got.delete_prefix("none:") if got.start_with?("none:")
        raise Cybertrain::Test::BrowserError, got.delete_prefix("error:") unless got.start_with?("ok")

        ids = Array.new(0) { "" }
        got.delete_prefix("ok").split(",").each { |id| ids << id unless id.empty? }
        return ids if !ids.empty? || Cybertrain::Clock.monotonic >= deadline

        sleep 0.05
      end
    end

    # Whether an op finds nothing, read again until it does or the wait
    # time ends.
    # @api private
    def system_gone(op, loc, value)
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = system_run(op, loc, value)
        return true if got == "ok"
        return false if Cybertrain::Clock.monotonic >= deadline

        sleep 0.05
      end
    end

    # The one Element of ids, raising for none or several.
    # @api private
    def system_one(ids, what)
      raise Cybertrain::Test::ElementNotFound, "Unable to find #{what}" if ids.empty?
      if ids.size > 1
        raise Cybertrain::Test::AmbiguousMatch, "Ambiguous match, found #{ids.size} elements matching #{what}"
      end

      Cybertrain::Test::Element.new(self, ids[0])
    end

    # @api private
    def system_elements(ids)
      out = Array.new(0) { Cybertrain::Test::Element.new(self, "") }
      ids.each { |id| out << Cybertrain::Test::Element.new(self, id) }
      out
    end

    # The with: filter as CT.run takes it: "" for none, "=<value>".
    # @api private
    def system_with(with) = with.nil? ? "" : "=#{with}"

    # @api private
    def system_with_part(with) = with.nil? ? "" : " with value #{with.inspect}"

    # Counts one assertion; fails with message unless ok.
    # @api private
    def system_assert(ok, message)
      Cybertrain::Test.count_assertion
      return nil if ok

      Cybertrain::Test.fail_with(message)
    end

    # An action, retried while nothing matches, up to the wait time.
    # @api private
    def system_act(op, loc, value)
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = system_run(op, loc, value)
        return nil if got == "ok"

        if got.start_with?("none:") && Cybertrain::Clock.monotonic < deadline
          sleep 0.05
          next
        end
        raise Cybertrain::Test::AmbiguousMatch, got.delete_prefix("many:") if got.start_with?("many:")
        raise Cybertrain::Test::ElementNotFound, got.delete_prefix("none:") if got.start_with?("none:")

        raise Cybertrain::Test::BrowserError, got.delete_prefix("error:")
      end
    end

    # A click, then the page it opens, if it opens one.
    # @api private
    def system_click(op, loc)
      system_navigation { system_act(op, loc, "") }
    end

    # Runs the block (which may start a navigation) and waits for the page
    # it opens to load.
    # @api private
    def system_navigation
      session = system_page
      b = Cybertrain::Test::Browser
      b.navigation_mark(session)
      yield
      b.pump(0.05)
      b.wait_loaded(session, 30.0) if b.navigated?(session)
      nil
    end

    # The shown text, read again until the block accepts it or the wait
    # time ends.
    # @api private
    def system_until
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = system_run("text", "", "")
        text = got.start_with?("ok") ? got.delete_prefix("ok") : ""
        return text if yield(text) || Cybertrain::Clock.monotonic >= deadline

        sleep 0.05
      end
    end

    # The number of visible elements matching selector (with text), read
    # again until the block accepts it or the wait time ends.
    # @api private
    def system_count_until(selector, text)
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = system_run("count", selector, text)
        n = got.start_with?("ok") ? got.delete_prefix("ok").to_i : 0
        return n if yield(n) || Cybertrain::Clock.monotonic >= deadline

        sleep 0.05
      end
    end

    # The block's String, read again until it is want or the wait time
    # ends: the last value read.
    # @api private
    def system_poll(want)
      deadline = Cybertrain::Clock.monotonic + Cybertrain::Test::System.wait_time
      while true
        got = yield
        return got if got == want || Cybertrain::Clock.monotonic >= deadline

        sleep 0.05
      end
    end

    # The page's path in the form of want: with the query when want has
    # one.
    # @api private
    def system_path_like(want)
      url = current_url
      path = current_path
      return path if want.index("?").nil?

      q = url.index("?")
      return path if q.nil?

      query = url[(q + 1)..].to_s
      query = query[0, query.index("#").to_i] unless query.index("#").nil?
      "#{path}?#{query}"
    end

    # " with text \"x\"" for a text filter, "" for none.
    # @api private
    def system_text_part(text)
      text.empty? ? "" : " with text #{text.inspect}"
    end

    # @api private
    def system_dialog(accept)
      b = Cybertrain::Test::Browser
      b.accept_dialogs = accept
      b.dialog_mark
      begin
        yield
      ensure
        b.accept_dialogs = true
      end
      raise Cybertrain::Test::ElementNotFound, "Unable to find modal dialog" unless b.dialog_seen?

      b.dialog_text
    end

    # The method name of the test being run, "test" when unknown.
    # @api private
    def system_case_name
      name = Cybertrain::Test.current_case_method
      name.empty? ? "test" : name
    end

    # Writes a PNG of the page to tmp/screenshots/<name>.png.
    # @api private
    def system_screenshot(name, full_page)
      png = Cybertrain::Test::Browser.screenshot(system_page, full_page)
      Dir.mkdir("tmp") unless File.directory?("tmp")
      Dir.mkdir(Cybertrain::Test::System::SCREENSHOTS) unless File.directory?(Cybertrain::Test::System::SCREENSHOTS)
      safe = name.gsub(/[^A-Za-z0-9_.-]/, "_")
      path = "#{Cybertrain::Test::System::SCREENSHOTS}/#{safe}.png"
      File.binwrite(path, png)
      path
    end
  end
end

module Cybertrain
  module Test
    module System
      # s with every run of whitespace one space, trimmed (what the page's
      # text is compared in).
      # @api private
      def self.normalize(s)
        s.split(/\s+/).reject(&:empty?).join(" ")
      end

      # At most 200 characters of the page's text, for a failure message.
      # @api private
      def self.excerpt(text)
        text.size > 200 ? "#{text[0, 200]}..." : text
      end
    end
  end
end

module Cybertrain
  module Test
    # An element of the page that {ActionDispatch::SystemTestCase#find},
    # `#all`, `#first`, `#find_field`, `#find_button` and `#find_link`
    # answer, as Capybara's Node::Element. It is marked in the page
    # (data-cybertrain-el); once the page leaves, using it raises
    # ElementNotFound.
    # @example
    #   row = find("tr", text: "Hello")
    #   row.find("a", text: "Edit").click
    #   all("li.item").map(&:text)          # => ["One", "Two"]
    #   find_field("Title").value           # => "Hello"
    # @api public
    class Element
      # @api private
      def initialize(test, id)
        @test = test
        @id = id
      end

      # The CSS selector that names this element in the page.
      # @return [String]
      # @api public
      def selector = "[data-cybertrain-el=\"#{@id}\"]"

      # Its shown text, whitespace collapsed ("" for a field: read #value).
      # @return [String]
      # @api public
      def text = @test.system_el("text", @id, "").delete_prefix("ok")

      # A field's value (a select's chosen option's value).
      # @return [String]
      # @api public
      def value = @test.system_el("value", @id, "").delete_prefix("ok")

      # The attribute `name`, nil when the element has none.
      # @param name [String, Symbol]
      # @return [String, nil]
      # @api public
      def [](name)
        got = @test.system_el("attr", @id, name.to_s)
        got == "nil" ? nil : got.delete_prefix("ok")
      end

      # The tag name, lower case ("a", "input").
      # @return [String]
      # @api public
      def tag_name = @test.system_el("tag", @id, "").delete_prefix("ok")

      # @return [Boolean]
      # @api public
      def visible? = @test.system_el("visible", @id, "") == "oktrue"

      # @return [Boolean] whether a checkbox or radio button is ticked
      # @api public
      def checked? = @test.system_el("checked", @id, "") == "oktrue"

      # @return [Boolean] whether an option is selected
      # @api public
      def selected? = @test.system_el("selected", @id, "") == "oktrue"

      # @return [Boolean]
      # @api public
      def disabled? = @test.system_el("disabled", @id, "") == "oktrue"

      # Clicks it and waits for the page it opens, if it opens one.
      # @return [nil]
      # @api public
      def click
        @test.system_navigation { @test.system_el("click", @id, "") }
        nil
      end

      # Types value into a field; for a checkbox or radio button, "true"
      # (or true) ticks it and anything else unticks it.
      # @param value [String, Boolean]
      # @return [nil]
      # @api public
      def set(value)
        @test.system_el("set", @id, value.to_s)
        nil
      end

      # Selects this option of its select box.
      # @return [nil]
      # @api public
      def select_option
        @test.system_el("select_option", @id, "")
        nil
      end

      # The one visible element inside this one matching the selector.
      # @param css [String]
      # @param text [String]
      # @return [Element]
      # @api public
      def find(css, text: "")
        ids = @test.system_ids("find", css.to_s, text.to_s, selector)
        @test.system_one(ids, "css #{css.to_s.inspect}#{@test.system_text_part(text.to_s)}")
      end

      # Every visible element inside this one matching the selector.
      # @param css [String]
      # @param text [String]
      # @return [Array<Element>]
      # @api public
      def all(css, text: "")
        @test.system_elements(@test.system_ids("find", css.to_s, text.to_s, selector))
      end

      # Whether its text includes text (no waiting).
      # @param text [String]
      # @return [Boolean]
      # @api public
      def has_text?(text) = self.text.include?(Cybertrain::Test::System.normalize(text.to_s))

      # @return [String]
      # @api public
      def inspect = "#<Cybertrain::Test::Element #{selector}>"
    end
  end
end
