# Cybertrain::Test::Browser: the Chrome that system tests drive
# (ActionDispatch::SystemTestCase, docs/design.md D179). One Chrome per test
# run, started on the first visit, spoken to over the Chrome DevTools
# Protocol (CDP) on the framework's WebSocket client: no Selenium, no
# chromedriver, no Ruby gem. Each test gets a page in a browser context of
# its own (its own cookies and storage), closed after the test.
#
# Chrome is found by CYBERTRAIN_CHROME, else the first of CHROME_NAMES on
# PATH, else the usual macOS application paths. It runs headless unless
# the test class said `driven_by :selenium, using: :chrome`.
require "base64"
require "json"
require "cybertrain/websocket/client"

module Cybertrain
  module Test
    # What an action raises when nothing on the page matches its locator
    # within the wait (Capybara::ElementNotFound in Rails).
    # @api public
    class ElementNotFound < StandardError; end

    # What an action raises when its locator matches more than one element
    # equally well (Capybara::Ambiguous in Rails).
    # @api public
    class AmbiguousMatch < StandardError; end

    # What a system test raises when Chrome cannot be started or stops
    # answering.
    # @api public
    class BrowserError < StandardError; end

    # The Chrome process of this test run and its DevTools connection.
    # @api private
    module Browser
      # Executable names looked up on PATH, in this order.
      CHROME_NAMES = ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome"].freeze
      # Where macOS installs Chrome and Chromium.
      MAC_PATHS = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                   "/Applications/Chromium.app/Contents/MacOS/Chromium"].freeze
      # What a run without Chrome says.
      NO_CHROME = "system tests need Chrome or Chromium: install one, or set CYBERTRAIN_CHROME to its executable".freeze
      # How long Chrome may take to start (seconds). The first start on a
      # cold CI runner took more than 20 once (PR #522); the wait ends as
      # soon as Chrome is ready.
      START_WAIT = 60.0
      # How long one DevTools command may take (seconds).
      CALL_WAIT = 30.0
      # The largest DevTools message read (a full-page screenshot is big).
      MAX_MESSAGE = 128 * 1024 * 1024

      @pid = 0
      @profile = ""
      @headless = true
      @ws = nil
      @next_id = 0
      # Per session id: the main frame is loading (Page.frameStartedLoading
      # seen and no Page.frameStoppedLoading after it).
      @loading = { "" => false }
      @loading.delete("")
      # Per session id: a navigation was requested since the mark.
      @navigated = { "" => false }
      @navigated.delete("")
      # Whether the next JavaScript dialog is accepted, and the text of the
      # last one.
      @accept_dialogs = true
      @dialog_text = ""
      @dialog_seen = false

      # Whether the window has no screen (`--headless=new`).
      # @param value [Boolean]
      def self.headless=(value)
        @headless = value
      end

      def self.headless? = @headless

      # The Chrome executable: CYBERTRAIN_CHROME, else CHROME_NAMES on PATH,
      # else MAC_PATHS; "" when there is none.
      # @return [String]
      def self.chrome_path
        given = ENV["CYBERTRAIN_CHROME"].to_s
        return given unless given.empty?

        dirs = ENV["PATH"].to_s.split(":")
        CHROME_NAMES.each do |name|
          dirs.each do |dir|
            next if dir.empty?

            path = "#{dir}/#{name}"
            return path if File.file?(path) && File.executable?(path)
          end
        end
        MAC_PATHS.each { |path| return path if File.file?(path) }
        ""
      end

      # Whether Chrome is running and connected.
      def self.running?
        !@ws.nil?
      end

      # Starts Chrome unless it runs: spawned with a fresh profile under the
      # temporary directory, its DevTools port read from the profile's
      # DevToolsActivePort file.
      # @raise [BrowserError] when there is no Chrome or it does not start
      def self.start
        return nil if running?

        chrome = chrome_path
        raise BrowserError, NO_CHROME if chrome.empty?

        tmp = ENV["TMPDIR"].to_s
        tmp = "/tmp" if tmp.empty?
        @profile = "#{tmp.chomp("/")}/cybertrain-chrome-#{Process.pid}-#{SecureRandom.hex(4)}"
        Dir.mkdir(@profile)
        args = Array.new(0) { "" }
        args << "--headless=new" if @headless
        # --no-sandbox: Chrome's sandbox refuses to start as root (a
        # container's CI user); the pages are the application's own.
        ["--no-sandbox", "--disable-gpu", "--disable-dev-shm-usage", "--no-first-run",
         "--no-default-browser-check", "--disable-extensions", "--disable-background-networking",
         "--disable-component-update", "--disable-sync", "--mute-audio", "--password-store=basic",
         "--remote-debugging-port=0", "--remote-allow-origins=*", "--user-data-dir=#{@profile}"].each { |a| args << a }
        args << "about:blank"
        @pid = Browser.spawn_chrome(chrome, args)
        port_file = "#{@profile}/DevToolsActivePort"
        lines = Browser.wait_for_port(port_file)
        url = "ws://127.0.0.1:#{lines[0]}#{lines[1]}"
        @ws = Cybertrain::WebSocket::Client.connect(url, timeout: 10, max_message: MAX_MESSAGE, allow_private: true)
        at_exit { Cybertrain::Test::Browser.stop }
        nil
      end

      # Process.spawn with Chrome's output dropped.
      def self.spawn_chrome(chrome, args)
        Process.spawn(chrome, *args, out: "/dev/null", err: "/dev/null")
      rescue SystemCallError => e
        raise BrowserError, "could not start #{chrome}: #{e.message}"
      end

      # The two lines of DevToolsActivePort (the port, the browser's path)
      # once Chrome wrote them.
      def self.wait_for_port(port_file)
        deadline = Cybertrain::Clock.monotonic + START_WAIT
        while Cybertrain::Clock.monotonic < deadline
          if File.exist?(port_file)
            lines = File.read(port_file).split("\n")
            return lines if lines.size >= 2 && !lines[1].to_s.empty?
          end
          sleep 0.05
        end
        Browser.kill
        raise BrowserError, "Chrome did not open its DevTools port within #{START_WAIT.to_i} s (#{chrome_path})"
      end

      # Closes the connection, ends Chrome and removes its profile.
      def self.stop
        ws = @ws
        @ws = nil
        unless ws.nil?
          begin
            ws.close
          rescue StandardError
            nil
          end
        end
        Browser.kill
        nil
      end

      def self.kill
        if @pid > 0
          begin
            Process.kill("TERM", @pid)
            Process.wait(@pid)
          rescue StandardError
            nil
          end
          @pid = 0
        end
        Browser.remove_tree(@profile) unless @profile.empty?
        @profile = ""
        nil
      end

      def self.remove_tree(path)
        if File.directory?(path) && !File.symlink?(path)
          Dir.children(path).each { |child| Browser.remove_tree("#{path}/#{child}") }
          Dir.rmdir(path)
        elsif File.exist?(path) || File.symlink?(path)
          File.delete(path)
        end
        nil
      rescue SystemCallError
        nil
      end

      # A JSON string literal of s.
      # @param s [String]
      # @return [String]
      def self.js(s)
        JSON.generate(s)
      end

      # Sends one DevTools command (params a JSON object's text) to the
      # browser (session "") or to a page's session, and answers the
      # "result" object of its reply. Events read meanwhile are noted
      # ({note_event}); a JavaScript dialog is answered at once.
      # @raise [BrowserError] on an error reply, a closed connection or no
      #   reply within CALL_WAIT
      def self.call(method, params, session)
        ws = @ws
        raise BrowserError, "the browser is not running" if ws.nil?

        @next_id += 1
        id = @next_id
        head = "{\"id\":#{id},\"method\":#{Browser.js(method)}"
        head += ",\"sessionId\":#{Browser.js(session)}" unless session.empty?
        ws.send_text("#{head},\"params\":#{params}}")
        deadline = Cybertrain::Clock.monotonic + CALL_WAIT
        while Cybertrain::Clock.monotonic < deadline
          msg = Browser.read_message(ws, 1)
          next if msg.nil?

          parsed = JSON.parse(msg)
          case parsed
          when Hash
            if parsed.key?("id")
              next unless parsed["id"].to_s == id.to_s

              err = parsed["error"]
              case err
              when Hash then raise BrowserError, "#{method}: #{err["message"]}"
              end
              res = parsed["result"]
              case res
              when Hash then return res
              end
              return {}
            end
            Browser.note_event(parsed)
          end
        end
        raise BrowserError, "#{method}: no answer from Chrome within #{CALL_WAIT.to_i} s"
      end

      # The next message's text within `wait` seconds, nil when none came.
      def self.read_message(ws, wait)
        m = ws.receive(wait)
        return nil if m.nil?

        m.ws_data
      rescue Cybertrain::WebSocket::Error => e
        @ws = nil
        raise BrowserError, "the connection to Chrome ended (#{e.message})"
      end

      # Reads events for up to `wait` seconds (or until `until_idle` and no
      # page of `session` loads).
      def self.pump(wait)
        ws = @ws
        return nil if ws.nil?

        deadline = Cybertrain::Clock.monotonic + wait
        while Cybertrain::Clock.monotonic < deadline
          msg = Browser.read_message(ws, 0.02)
          next if msg.nil?

          parsed = JSON.parse(msg)
          case parsed
          when Hash then Browser.note_event(parsed) unless parsed.key?("id")
          end
        end
        nil
      end

      # Notes what a page did: navigations and loads of its main frame,
      # and JavaScript dialogs, which are accepted or dismissed at once
      # ({accept_dialogs=}).
      def self.note_event(event)
        method = event["method"].to_s
        session = event["sessionId"].to_s
        params = event["params"]
        case params
        when Hash
          if method == "Page.javascriptDialogOpening"
            @dialog_text = params["message"].to_s
            @dialog_seen = true
            Browser.answer_dialog(session)
          elsif method == "Page.frameStartedLoading" || method == "Page.frameRequestedNavigation"
            if Browser.main_frame?(params, session)
              @loading[session] = true
              @navigated[session] = true
            end
          elsif method == "Page.frameStoppedLoading"
            @loading[session] = false if Browser.main_frame?(params, session)
          end
        end
        nil
      end

      # Main frames' ids by session (a page's main frame id is its target id).
      @frames = { "" => "" }
      @frames.delete("")

      def self.main_frame?(params, session)
        params["frameId"].to_s == @frames[session].to_s
      end

      # Sends Page.handleJavaScriptDialog without waiting for its reply.
      def self.answer_dialog(session)
        ws = @ws
        return nil if ws.nil?

        @next_id += 1
        accept = @accept_dialogs ? "true" : "false"
        ws.send_text("{\"id\":#{@next_id},\"method\":\"Page.handleJavaScriptDialog\",\"sessionId\":#{Browser.js(session)}," \
                     "\"params\":{\"accept\":#{accept},\"promptText\":\"\"}}")
        nil
      end

      # Whether dialogs (confirm, alert, prompt) are accepted (the default)
      # or dismissed.
      def self.accept_dialogs=(value)
        @accept_dialogs = value
      end

      # Forgets the last dialog.
      def self.dialog_mark
        @dialog_seen = false
        @dialog_text = ""
        nil
      end

      def self.dialog_seen? = @dialog_seen
      def self.dialog_text = @dialog_text

      # A new page in a browser context of its own: [context id, target
      # id, session id].
      def self.open_page(width, height)
        start
        ctx = Browser.str_of(call("Target.createBrowserContext", "{\"disposeOnDetach\":true}", ""), "browserContextId")
        target = Browser.str_of(call("Target.createTarget",
                                     "{\"url\":\"about:blank\",\"browserContextId\":#{Browser.js(ctx)}}", ""), "targetId")
        session = Browser.str_of(call("Target.attachToTarget",
                                      "{\"targetId\":#{Browser.js(target)},\"flatten\":true}", ""), "sessionId")
        @frames[session] = target
        @loading[session] = false
        @navigated[session] = false
        call("Page.enable", "{}", session)
        call("Emulation.setDeviceMetricsOverride",
             "{\"width\":#{width},\"height\":#{height},\"deviceScaleFactor\":1,\"mobile\":false}", session)
        [ctx, target, session]
      end

      # Closes a page's browser context (its cookies and storage go too).
      def self.close_page(ctx, session)
        @frames.delete(session)
        @loading.delete(session)
        @navigated.delete(session)
        return nil unless running?

        call("Target.disposeBrowserContext", "{\"browserContextId\":#{Browser.js(ctx)}}", "")
        nil
      rescue BrowserError
        nil
      end

      def self.str_of(result, key)
        result[key].to_s
      end

      # Forgets the navigations seen so far on session.
      def self.navigation_mark(session)
        @navigated[session] = false
        nil
      end

      # Whether a navigation of session's main frame began since the mark.
      def self.navigated?(session)
        @navigated[session] == true
      end

      def self.loading?(session)
        @loading[session] == true
      end

      # Waits (up to `wait` seconds) until session's main frame stops
      # loading.
      def self.wait_loaded(session, wait)
        deadline = Cybertrain::Clock.monotonic + wait
        while Browser.loading?(session) && Cybertrain::Clock.monotonic < deadline
          Browser.pump(0.05)
        end
        nil
      end

      # Runs `expression` in session's page and answers its value as a
      # String (the expression must answer a String).
      # @raise [BrowserError] when it throws
      def self.evaluate(session, expression)
        res = call("Runtime.evaluate",
                   "{\"expression\":#{Browser.js(expression)},\"returnByValue\":true,\"awaitPromise\":true}", session)
        details = res["exceptionDetails"]
        case details
        when Hash
          ex = details["exception"]
          text = details["text"].to_s
          case ex
          when Hash
            d = ex["description"].to_s
            text = d unless d.empty?
          end
          raise BrowserError, "JavaScript error: #{text}"
        end
        value = res["result"]
        case value
        when Hash then return value["value"].to_s
        end
        ""
      end

      # Goes to url and waits for the page to load.
      def self.navigate(session, url, wait)
        @loading[session] = true
        res = call("Page.navigate", "{\"url\":#{Browser.js(url)}}", session)
        failed = res["errorText"].to_s
        unless failed.empty?
          @loading[session] = false
          raise BrowserError, "could not open #{url}: #{failed}"
        end
        wait_loaded(session, wait)
      end

      # A PNG of session's page (the viewport, or the whole page).
      def self.screenshot(session, full_page)
        params = full_page ? "{\"format\":\"png\",\"captureBeyondViewport\":true}" : "{\"format\":\"png\"}"
        data = call("Page.captureScreenshot", params, session)["data"].to_s
        Base64.decode64(data)
      end

      # Gives the file input marked `data-cybertrain-upload` the files at
      # paths (absolute).
      def self.set_files(session, paths)
        doc = call("DOM.getDocument", "{\"depth\":0}", session)["root"]
        root = 0
        case doc
        when Hash then root = doc["nodeId"].to_s.to_i
        end
        node = call("DOM.querySelector", "{\"nodeId\":#{root},\"selector\":\"[data-cybertrain-upload]\"}", session)["nodeId"]
        list = Array.new(0) { "" }
        paths.each { |p| list << Browser.js(p) }
        call("DOM.setFileInputFiles", "{\"files\":[#{list.join(",")}],\"nodeId\":#{node.to_s.to_i}}", session)
        nil
      end
    end
  end
end
