# `cybertrain generate oauth x line`: sign-in with X, Facebook, LINE or
# another provider's spinel-oauth package, in an application that has
# `cybertrain generate authentication` (docs/design.md D255). CRuby only, as
# a gem's generator is, which it is written like (generator_gems.rb). It
# writes the files under oauth/templates/ (all the application's own from
# then on) and makes the edits that connect them:
#
#   spin.toml                             spinel-oauth and the providers
#   config/app.rb                         the client ids and secrets; loads
#                                         lib/oauth_providers.rb
#   config/routes.rb
#   app/models/user.rb                    has_many :identities
#   app/views/sessions/new.html.erb       the buttons
#   app/views/accounts/edit.html.erb      the link to /connections
#
# An edit whose place is gone is printed for the reader to make. Run again,
# it changes nothing; run again with another provider, it adds that one.
require "cybertrain/cli/generator_base"

class Cybertrain::Generators::OauthGenerator < Cybertrain::Generators::Base
  usage <<~TEXT.chomp
    usage: cybertrain generate oauth PROVIDER... [--force]
           cybertrain generate oauth NAME --package GIT_URL@REF [--force]

    PROVIDER is x, facebook or line. Another provider's package is named
    spinel-oauth-NAME and defines SpinelOauth::<Name>Provider.
    Run `cybertrain generate authentication` first.
  TEXT

  # A spin package: where it is, and the release this generator writes for.
  Package = Struct.new(:name, :git, :ref)

  # The versions tested together (script/oauth-e2e): spin takes the
  # application's own spin.toml over what the packages ask for.
  HOME = "https://github.com/saeki-mototsune"
  BASE = Package.new("spinel-oauth", "#{HOME}/spinel-oauth", "v0.1.0")
  PROVIDERS = {
    "x" => Package.new("spinel-oauth-x", "#{HOME}/spinel-oauth-x", "v0.1.0"),
    "facebook" => Package.new("spinel-oauth-facebook", "#{HOME}/spinel-oauth-facebook", "v0.1.0"),
    "line" => Package.new("spinel-oauth-line", "#{HOME}/spinel-oauth-line", "v0.1.0")
  }.freeze

  TEMPLATES = File.expand_path("oauth/templates", __dir__)
  # A template's name ends in this: with its @IF ...@ lines it is not Ruby
  # (or ERB, or YAML) for a check of the repository's files to read.
  TEMPLATE = ".tt"
  PROVIDERS_FILE = "lib/oauth_providers.rb"
  # Written in an application people can sign up in, and not in one that
  # invites them.
  SIGN_UP_FILES = %w[
    app/controllers/oauth_emails_controller.rb app/mailers/oauth_mailer.rb
    app/views/oauth_emails/new.html.erb app/views/oauth_emails/edit.html.erb app/views/mail/_oauth_code.html.erb
  ].freeze

  def generate
    packages = requested_packages
    require_authentication!
    @names = (present_names + packages.keys).uniq
    @manual = []
    files = template_files
    files[migration_path("create_identities")] = template("migration.rb")
    files = files_missing(files) if exist?(PROVIDERS_FILE) && !force?
    providers = providers_file
    files[PROVIDERS_FILE] = providers unless providers.nil?
    create_files(files)
    edit_application
    add_dependency(BASE)
    packages.each_value { |package| add_dependency(package) }
    print_summary
  end

  private

  # ---- the arguments ---------------------------------------------------

  def requested_packages
    names = args.dup
    at = names.index("--package")
    source = nil
    unless at.nil?
      source = names[at + 1].to_s
      names.slice!(at, 2)
      refuse self.class.usage if names.size != 1
    end
    refuse self.class.usage if names.empty? || names.any? { |name| name.start_with?("-") }

    names.uniq.to_h { |name| [name, source.nil? ? known_package(name) : given_package(name, source)] }
  end

  def known_package(name)
    PROVIDERS.fetch(name) do
      refuse "no provider #{name.inspect} (#{PROVIDERS.keys.join(", ")}); " \
             "for another one's package: cybertrain generate oauth NAME --package GIT_URL@REF"
    end
  end

  def given_package(name, source)
    unless name.match?(/\A[a-z][a-z0-9_]*\z/)
      refuse "bad provider name #{name.inspect}: lowercase letters, digits and _"
    end

    url, _, ref = source.rpartition("@")
    refuse "--package takes GIT_URL@REF, as in https://github.com/me/spinel-oauth-#{name}@v1.0.0" unless url.include?("/") && !ref.empty?

    Package.new("spinel-oauth-#{name.tr("_", "-")}", url, ref)
  end

  # ---- the application ---------------------------------------------------

  def require_authentication!
    refuse "config/routes.rb not found: run this inside a cybertrain app" unless exist?("config/routes.rb")
    needed = %w[app/models/user.rb app/controllers/concerns/authentication.rb app/controllers/passwords_controller.rb]
    needed.each do |path|
      refuse "#{path} not found: run `cybertrain generate authentication` first" unless exist?(path)
    end
  end

  # What the templates' @IF ...@ lines ask.
  def flags
    @flags ||= begin
      sign_up = exist?("app/controllers/registrations_controller.rb")
      { "sign_up" => sign_up, "invite_only" => !sign_up,
        "confirmable" => read_text("app/models/user.rb").match?(/^\s*def confirmed\?/) }
    end
  end

  def exist?(path) = File.exist?(File.join(root, path))
  def read_text(path) = File.read(File.join(root, path), encoding: "UTF-8")

  def base_url_env
    read_text("config/app.rb")[/setting_string :base_url, env: "([^"]+)"/, 1] || "the base_url setting"
  end

  # ---- the files ---------------------------------------------------------

  def template_files
    paths = Dir.glob("{app,config,test}/**/*#{TEMPLATE}", base: TEMPLATES).map { |path| path.delete_suffix(TEMPLATE) }
    paths -= SIGN_UP_FILES unless flags["sign_up"]
    paths.sort.to_h { |path| [path, template(path)] }
  end

  # Run again (to add a provider, say), it leaves the files there are as the
  # application has made them.
  def files_missing(files)
    there, missing = files.partition { |path, _| exist?(path) }
    there.each { |path, _| puts "exist #{path}" }
    missing.to_h
  end

  # A template with its @IF flag@ ... @END@ parts, which may nest, kept or
  # left out.
  def template(path)
    kept = [true]
    lines = File.read(File.join(TEMPLATES, "#{path}#{TEMPLATE}"), encoding: "UTF-8").lines.select do |line|
      if (flag = line[/\A@IF (\w+)@$/, 1])
        kept.push(kept.last && flags.fetch(flag))
        false
      elsif line == "@END@\n"
        kept.pop
        false
      else
        kept.last
      end
    end
    lines.join.gsub("@BASE_URL_ENV@") { base_url_env }
  end

  # lib/oauth_providers.rb for `names`.
  def providers_source(names)
    requires = names.map { |name| "require \"spinel-oauth-#{name.tr("_", "-")}\"\n" }.join
    list = names.map do |name|
      "      @providers << SpinelOauth::#{class_name(name)}Provider.new(" \
        "c.string_setting(:#{name}_client_id), c.string_setting(:#{name}_client_secret))\n"
    end.join
    template(PROVIDERS_FILE).sub("@REQUIRES@\n") { requires }.sub("@PROVIDERS@\n") { list }
  end

  # The providers an earlier run wrote.
  def present_names
    return [] unless exist?(PROVIDERS_FILE)

    read_text(PROVIDERS_FILE).scan(/string_setting\(:([a-z][a-z0-9_]*)_client_id\)/).flatten
  end

  # The file's new content; nil when it was edited and stays, with the lines
  # to add printed at the end.
  def providers_file
    wanted = providers_source(@names)
    return wanted if !exist?(PROVIDERS_FILE) || force?

    present = present_names
    if read_text(PROVIDERS_FILE) == providers_source(present)
      File.write(File.join(root, PROVIDERS_FILE), wanted)
      puts "update #{PROVIDERS_FILE} (#{@names.join(", ")})" unless present == @names
      return wanted
    end
    (@names - present).each do |name|
      @manual << "#{PROVIDERS_FILE}: require \"spinel-oauth-#{name.tr("_", "-")}\", and in OauthProviders.providers\n" \
                 "    @providers << SpinelOauth::#{class_name(name)}Provider.new(" \
                 "c.string_setting(:#{name}_client_id), c.string_setting(:#{name}_client_secret))"
    end
    nil
  end

  # ---- the edits ---------------------------------------------------------

  def edit_application
    add_route routes
    add_settings
    insert("config/app.rb", "../lib/oauth_providers", /\A/, "require_relative \"../lib/oauth_providers\"\n\n")
    insert("app/models/user.rb", ":identities", /^class User\b.*\n/,
           "  # The accounts at providers that sign this user in (cybertrain generate oauth).\n" \
           "  has_many :identities, dependent: :delete_all\n\n")
    insert("app/views/sessions/new.html.erb", "oauth/sign_in", /^<% end %>\n/, "\n<%= render \"oauth/sign_in\" %>\n")
    insert("app/views/accounts/edit.html.erb", "oauth/account", %r{^<h1>.*</h1>\n}, "\n<%= render \"oauth/account\" %>\n")
    # The adapter's client and the code's store; the mail needs the job thread
    # `generate authentication` added.
    add_subsystem("cybertrain/cache")
  end

  def routes
    lines = ["post \"/auth/:provider\", to: \"oauth#start\", as: \"oauth_start\"",
             "get \"/auth/:provider/callback\", to: \"oauth#callback\", as: \"oauth_callback\"",
             "resources :connections, only: [:index, :destroy]"]
    lines << "resource :oauth_email, only: [:new, :create, :edit, :update]" if flags["sign_up"]
    lines.join("\n")
  end

  # The settings of the providers config/app.rb has none for.
  def add_settings
    missing = @names.reject { |name| read_text("config/app.rb").include?("setting_string :#{name}_client_id") }
    lines = missing.flat_map do |name|
      env = name.upcase
      ["  c.setting_string :#{name}_client_id, env: \"#{env}_CLIENT_ID\", default: \"\"\n",
       "  c.setting_string :#{name}_client_secret, env: \"#{env}_CLIENT_SECRET\", default: \"\", secret: true\n"]
    end
    return puts("identical config/app.rb (the providers' settings)") if missing.empty?

    insert("config/app.rb", "setting_string :#{missing.first}_client_id", /^Cybertrain\.configure do.*\n/,
           "  # Sign-in providers: one without both values is not offered.\n#{lines.join}\n")
  end

  # Puts text after the first match of place, unless the file has mark
  # already.
  def insert(path, mark, place, text)
    source = exist?(path) ? read_text(path) : ""
    if source.include?(mark)
      puts "identical #{path} (#{mark})"
    elsif (found = source.match(place))
      at = found.end(0)
      File.write(File.join(root, path), source[0, at] + text + source[at..])
      puts "insert #{path} (#{mark})"
    else
      @manual << "#{path}: add\n#{text.strip.gsub(/^/, "    ")}"
    end
  end

  def add_dependency(package)
    add_package(package.name, git: package.git, ref: package.ref)
  end

  def print_summary
    unless @manual.empty?
      puts "", "make these changes by hand (their place was not found):"
      @manual.each { |change| puts "  #{change}" }
    end
    puts "", "next:", "  cybertrain spin lock", "  cybertrain db migrate", "  cybertrain test"
    @names.each do |name|
      env = name.upcase
      puts "  # #{name}: set #{env}_CLIENT_ID and #{env}_CLIENT_SECRET; the callback URL is <your address>/auth/#{name}/callback"
    end
  end
end
