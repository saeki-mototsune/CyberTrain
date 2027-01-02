require "cybertrain/test"
require "cybertrain/i18n"
require "cybertrain/generator/locale_yaml"
require_relative "support/zone_swap"

# I18n (docs/design.md D79): t with interpolation,
# defaults, count: plurals and the fallback to the default locale, the
# missing-key modes, the plural rules, and the thread-local locale. Runs
# under CRuby (`ruby -I. test/i18n.rb`) and compiled (`spin test
# test/i18n.rb`): the application dictionary is the hand-written pair of
# lookups below, installed as gen/locales.rb installs Gen::Locales; the
# bundled dictionary is cybertrain/locales/bundled.rb.
module TestLocales
  def self.lookup(key)
    case key
    when "en.greeting" then "Hello, %{name}"
    when "ja.greeting" then "こんにちは、%{name}"
    when "en.only_en" then "Only English"
    when "en.literal" then "100%%{x}"
    when "en.two_vars" then "%{a} and %{b}, 50%% off"
    when "en.inbox.zero" then "No messages"
    when "en.inbox.one" then "One message"
    when "en.inbox.other" then "%{count} messages"
    when "en.items.one" then "%{count} item"
    when "en.items.other" then "%{count} items"
    when "ja.items.other" then "%{count}個"
    when "ru.apples.one" then "%{count} яблоко"
    when "ru.apples.few" then "%{count} яблока"
    when "ru.apples.many" then "%{count} яблок"
    when "fr.lines.one" then "%{count} ligne"
    when "fr.lines.other" then "%{count} lignes"
    when "en.hello" then "Hello"
    when "ja.hello" then "こんにちは"
    when "en.errors.messages.blank" then "Overridden"
    # A plural mapping where the bundled ja dictionary holds a scalar, and
    # a scalar where the bundled en dictionary holds a plural mapping.
    when "ja.errors.template.header.other" then "%{model}: %{count}件のエラー"
    when "en.datetime.distance_in_words.x_minutes" then "%{count} minute(s)"
    # Only the zero form of a bundled one/other key, and only the one form of
    # bundled about_x_months.
    when "en.datetime.distance_in_words.x_days.zero" then "today"
    when "en.datetime.distance_in_words.about_x_months.one" then "about a month"
    when "en.odd_marks" then "%{a b}, %{}, %{x-y}, 5% and %{"
    end
  end

  def self.lookup_list(key)
    case key
    when "en.colors" then ["red", "green"]
    when "ja.date.abbr_month_names" then ["", "一月", "二月"]
    else []
    end
  end

  def self.resolver = ->(key) { TestLocales.lookup(key) }
  def self.list_resolver = ->(key) { TestLocales.lookup_list(key) }
end

I18n.install_dictionary(TestLocales.resolver, TestLocales.list_resolver)

# The state each test starts from: English default, en/ja/fr/ru available,
# the development missing-key mode, and :en on this thread.
def reset_i18n
  I18n.default_locale = :en
  I18n.available_locales = [:en, :ja, :fr, :ru]
  I18n.raise_on_missing = false
  I18n.mark_missing = true
  I18n.locale = :en
  nil
end

# One request's worth on its own thread: set the locale, wait until the
# other thread has set its own and rendered, then render.
module LocaleThreads
  def self.request_a(ready, go, out)
    I18n.locale = :ja
    ready.push("a set ja")
    go.pop
    text = "a: #{I18n.locale} #{I18n.t("hello")}"
    out.push(text)
    nil
  end

  def self.request_b(ready, go, out)
    ready.pop
    I18n.locale = :en
    text = "b: #{I18n.locale} #{I18n.t("hello")}"
    out.push(text)
    go.push("b done")
    nil
  end

  def self.start_a(ready, go, out) = Thread.new { LocaleThreads.request_a(ready, go, out) }
  def self.start_b(ready, go, out) = Thread.new { LocaleThreads.request_b(ready, go, out) }
end

test "t with interpolation, default and fallback to the default locale" do
  reset_i18n
  I18n.locale = :ja
  assert_equal "こんにちは、Ann", I18n.t("greeting", name: "Ann")
  assert_equal "Only English", I18n.t("only_en")
  assert_equal "fallback", I18n.t("nope", default: "fallback")
  assert_equal "Only English", I18n.t("nope", default: :only_en)
  assert_equal "Hello, Bo", I18n.t("greeting", name: "Bo", locale: :en)
  assert_equal "Hello, Cy", I18n.translate("greeting", name: "Cy", locale: "en")
  assert_equal "こんにちは", I18n.t(:hello)
  # A String default is interpolated too; a Symbol default that is itself
  # missing reports the key asked for.
  assert_equal "Hi Di", I18n.t("nope", default: "Hi %{name}", name: "Di")
  assert_equal "translation missing: ja.nope", I18n.t("nope", default: :also_nope)
  assert_equal "Only English", I18n.t("nope", default: [:also_nope, :only_en, "last"])
  assert_equal "last Di", I18n.t("nope", default: [:also_nope, nil, "last %{name}"], name: "Di")
  assert_equal "translation missing: ja.nope", I18n.t("nope", default: [:also_nope])
  assert_equal "2 rows", I18n.t("nope", default: { one: "a row", other: "%{count} rows" }, count: 2, locale: :en)
  assert_equal "a row", I18n.t("nope", default: [:also_nope, { one: "a row", other: "%{count} rows" }], count: 1, locale: :en)
  assert_equal "1 rows", I18n.t("nope", default: { one: "a row", other: "%{count} rows" }, count: 1)
  assert_equal "none", I18n.t("nope", default: { "zero" => "none", "other" => "%{count} rows" }, count: 0)
  assert_equal "default: with plural forms needs count:",
               assert_raises("ArgumentError") { I18n.t("nope", default: { one: "a", other: "b" }) }
  assert_equal "default: has no form other: for count: 2",
               assert_raises("ArgumentError") { I18n.t("nope", default: { one: "a" }, count: 2, locale: :en) }
  # scope: goes before the key, and before a Symbol default.
  assert_equal " and ", I18n.t(:two_words_connector, scope: "support.array", locale: :en)
  assert_equal ", ", I18n.t("words_connector", scope: [:support, :array], locale: :en)
  assert_equal ", ", I18n.t("nope", scope: [:support, "array"], default: :words_connector, locale: :en)
  assert_equal "こんにちは", I18n.t(:hello, scope: nil)
  assert_equal "translation missing: ja.a.b.nope", I18n.t("nope", scope: "a.b", default: :hello)
  assert_equal "x %{scope}", I18n.t("nope", scope: "a", default: "x %%{scope}")
  assert_raises("I18n::InvalidLocale") { I18n.t("hello", locale: :xx) }
  assert_equal :ja, I18n.locale
end

test "interpolation, %%, count zero and a missing argument" do
  reset_i18n
  assert_equal "100%{x}", I18n.t("literal")
  assert_equal "100%{x}", I18n.t("literal", x: "ignored")
  assert_equal "1 and 2, 50% off", I18n.t("two_vars", a: 1, b: "2")
  assert_equal "No messages", I18n.t("inbox", count: 0)
  assert_equal "One message", I18n.t("inbox", count: 1)
  assert_equal "7 messages", I18n.t("inbox", count: 7)
  assert_equal "0 items", I18n.t("items", count: 0)
  assert_equal "1 item", I18n.t("items", count: 1)
  assert_equal "2 items", I18n.t("items", count: 2)
  message = assert_raises("I18n::MissingInterpolationArgument") { I18n.t("greeting") }
  assert_equal "missing interpolation argument :name in \"Hello, %{name}\"", message
  message = assert_raises("ArgumentError") { I18n.t("items", count: "2") }
  assert_equal "count: must be an Integer (got String)", message
  # ja has only `other`; ru and fr pick their own categories.
  assert_equal "1個", I18n.t("items", count: 1, locale: :ja)
  assert_equal ["21 яблоко", "3 яблока", "11 яблок"], [21, 3, 11].map { |n| I18n.t("apples", count: n, locale: :ru) }
  assert_equal ["0 ligne", "2 lignes"], [0, 2].map { |n| I18n.t("lines", count: n, locale: :fr) }
  # count_text: interpolates %{count} without choosing a plural form.
  assert_equal "1.5 messages", I18n.t("inbox.other", count_text: "1.5")
  # A count on a scalar entry only interpolates.
  assert_equal "Only English", I18n.t("only_en", count: 3)
end

test "plural rules for en, fr, ru, ja and zh" do
  reset_i18n
  assert_equal [:one, :other], [1, 2].map { |n| I18n.plural_category(:en, n) }
  assert_equal [:other, :other], [0, 21].map { |n| I18n.plural_category(:en, n) }
  assert_equal [:one, :one, :other, :many], [0, 1, 2, 1_000_000].map { |n| I18n.plural_category(:fr, n) }
  assert_equal [:many, :other], [3_000_000, 1_500_000].map { |n| I18n.plural_category(:fr, n) }
  assert_equal [:one, :few, :many, :many, :one, :few, :many], [1, 2, 5, 11, 21, 22, 112].map { |n| I18n.plural_category(:ru, n) }
  assert_equal [:many, :many, :few, :many], [0, 12, 104, 114].map { |n| I18n.plural_category(:ru, n) }
  assert_equal [:other, :other], [I18n.plural_category(:ja, 1), I18n.plural_category(:zh, 1)]
  assert_equal :other, I18n.plural_category(:"zh-TW", 1)
  assert_equal :one, I18n.plural_category(:"pt-BR", 1)
  assert_equal :other, I18n.plural_category(:"pt-BR", 2)
  assert_equal :many, I18n.plural_category(:"ru-RU", 5)
  assert_equal :one, I18n.plural_category(:xx, 1)
end

test "missing keys: development text, production humanised, raise" do
  reset_i18n
  assert_equal "translation missing: en.posts.no_such_key", I18n.t("posts.no_such_key")
  I18n.locale = :ja
  assert_equal "translation missing: ja.posts.no_such_key", I18n.t("posts.no_such_key")
  I18n.locale = :en
  I18n.mark_missing = false
  assert_equal "No such key", I18n.t("posts.no_such_key")
  assert_equal "Nope", I18n.t("nope")
  I18n.raise_on_missing = true
  message = assert_raises("I18n::MissingTranslationData") { I18n.t("posts.no_such_key") }
  assert_equal "translation missing: en.posts.no_such_key", message
  # A default still answers before the missing-key mode applies.
  assert_equal "kept", I18n.t("posts.no_such_key", default: "kept")
  assert_equal "Bar baz", I18n.humanize_key("bar_baz")
  assert_equal "Title", I18n.humanize_key("TITLE")
  assert_equal "", I18n.humanize_key("")
  assert_equal "translation missing: ja.foo.bar", I18n.missing_text("ja.foo.bar")
end

test "with_locale restores the locale on raise and answers the block's value" do
  reset_i18n
  assert_equal "こんにちは", I18n.with_locale(:ja) { I18n.t("hello") }
  assert_equal :en, I18n.locale
  inside = ""
  begin
    I18n.with_locale(:ja) do
      inside = I18n.locale.to_s
      raise ArgumentError, "x"
    end
  rescue ArgumentError => e
    inside = "#{inside} #{e.message}"
  end
  assert_equal "ja x", inside
  assert_equal :en, I18n.locale
  I18n.locale = :ja
  nested = I18n.with_locale(:en) { "#{I18n.locale}/#{I18n.with_locale(:fr) { I18n.locale.to_s }}/#{I18n.locale}" }
  assert_equal "en/fr/en", nested
  assert_equal :ja, I18n.locale
  assert_raises("I18n::InvalidLocale") { I18n.with_locale(:xx) { "never" } }
  assert_equal :ja, I18n.locale
end

test "overlapping requests on two threads keep their own locales" do
  reset_i18n
  ready = Queue.new
  go = Queue.new
  out = Queue.new
  a = LocaleThreads.start_a(ready, go, out)
  b = LocaleThreads.start_b(ready, go, out)
  a.join
  b.join
  # B rendered while A held :ja, then A rendered after B set :en.
  assert_equal "b: en Hello", out.pop
  assert_equal "a: ja こんにちは", out.pop
  assert_equal :en, I18n.locale
  I18n.locale = :ja
  c = Thread.new { I18n.locale.to_s }
  # A new thread starts at the default locale, whatever this one holds.
  assert_equal "en", c.value
  assert_equal :ja, I18n.locale
end

test "locale= accepts names of available locales only" do
  reset_i18n
  I18n.locale = "ja"
  assert_equal :ja, I18n.locale
  I18n.locale = :fr
  assert_equal :fr, I18n.locale
  message = assert_raises("I18n::InvalidLocale") { I18n.locale = "xx" }
  assert_equal "\"xx\" is not an available locale", message
  assert_raises("I18n::InvalidLocale") { I18n.locale = "JA" }
  assert_raises("I18n::InvalidLocale") { I18n.locale = :zh }
  assert_equal :fr, I18n.locale
  assert_equal false, I18n.locale_available?("../en")
  assert_equal false, I18n.locale_available?("JA")
  assert_equal false, I18n.locale_available?("xx")
  assert_equal false, I18n.locale_available?("")
  assert_equal true, I18n.locale_available?("ja")
  assert_equal true, I18n.locale_available?(:ru)
  assert_equal [:en, :ja, :fr, :ru], I18n.available_locales
  # nil puts the thread back on the default locale.
  I18n.locale = nil
  assert_equal :en, I18n.locale
  I18n.default_locale = :ja
  assert_equal :ja, I18n.locale
  assert_equal :ja, I18n.default_locale
  I18n.available_locales = []
  assert_equal [:ja], I18n.available_locales
  # locale= accepts exactly what locale_available? accepts: a default
  # locale missing from the list is refused, as in Rails.
  I18n.default_locale = :en
  I18n.available_locales = [:ja]
  assert_equal false, I18n.locale_available?(:en)
  message = assert_raises("I18n::InvalidLocale") { I18n.locale = :en }
  assert_equal "\"en\" is not an available locale", message
  I18n.locale = nil
  assert_equal :en, I18n.locale
end

test "translate_list reads arrays; the application overrides the bundled dictionary" do
  reset_i18n
  assert_equal "Sun", I18n.translate_list("date.abbr_day_names")[0]
  assert_equal 7, I18n.translate_list("date.abbr_day_names").size
  assert_equal "Overridden", I18n.t("errors.messages.blank")
  assert_equal "を入力してください", I18n.t("errors.messages.blank", locale: :ja)
  assert_equal ["red", "green"], I18n.translate_list("colors")
  assert_equal ["red", "green"], I18n.translate_list("colors", locale: :ja)
  assert_equal ["", "一月", "二月"], I18n.translate_list("date.abbr_month_names", locale: :ja)
  assert_equal "日", I18n.translate_list("date.abbr_day_names", locale: :ja)[0]
  assert_equal [], I18n.translate_list("nope")
end

test "a plural mapping and a scalar at one key: the application's shape wins" do
  reset_i18n
  # Bundled ja holds errors.template.header as a scalar; the application a
  # mapping with `other`: the application's form answers.
  assert_equal "投稿: 2件のエラー", I18n.t("errors.template.header", count: 2, model: "投稿", locale: :ja)
  # Without count: a mapping is no text, and the application's mapping
  # hides the bundled scalar: the key falls back to en, where it is a
  # bundled mapping again, so it is missing.
  assert_equal "translation missing: ja.errors.template.header", I18n.t("errors.template.header", model: "x", locale: :ja)
  # Bundled en holds x_minutes as a one/other mapping; the application a
  # scalar, which answers for every count.
  assert_equal "1 minute(s)", I18n.t("datetime.distance_in_words.x_minutes", count: 1)
  assert_equal "5 minute(s)", I18n.t("datetime.distance_in_words.x_minutes", count: 5)
  # The bundled forms answer where the application has nothing.
  assert_equal "about 1 hour", I18n.t("datetime.distance_in_words.about_x_hours", count: 1)
  assert_equal "about 3 hours", I18n.t("datetime.distance_in_words.about_x_hours", count: 3)
  assert_equal "1 error prohibited this post from being saved", I18n.t("errors.template.header", count: 1, model: "post")
end

test "an application form beside a bundled plural mapping merges with the bundled forms" do
  reset_i18n
  # The application adds only x_days.zero; bundled en holds one/other.
  assert_equal "today", I18n.t("datetime.distance_in_words.x_days", count: 0)
  assert_equal "1 day", I18n.t("datetime.distance_in_words.x_days", count: 1)
  assert_equal "5 days", I18n.t("datetime.distance_in_words.x_days", count: 5)
  # The application overrides only about_x_months.one; other stays bundled.
  assert_equal "about a month", I18n.t("datetime.distance_in_words.about_x_months", count: 1)
  assert_equal "about 4 months", I18n.t("datetime.distance_in_words.about_x_months", count: 4)
  # ja is untouched: bundled ja's scalar answers.
  assert_equal "5日", I18n.t("datetime.distance_in_words.x_days", count: 5, locale: :ja)
end

test "interpolation names are \\w+; anything else stays literal" do
  reset_i18n
  assert_equal "%{a b}, %{}, %{x-y}, 5% and %{", I18n.t("odd_marks")
  assert_equal "%{a b}, %{}, %{x-y}, 5% and %{", I18n.t("odd_marks", "a b": "z", "x-y": "w")
  assert_equal "ok_1 then 9", I18n.t("nope", default: "%{ok_1} then %{N9}", ok_1: "ok_1", N9: 9)
end

# Tuesday, 2026-11-10, 09:05 UTC (the morning) and 15:30:07 (the afternoon).
L_MORNING = Time.utc(2026, 11, 10, 9, 5)
L_AFTERNOON = Time.utc(2026, 11, 10, 15, 30, 7)
L_DAY = Date.new(2026, 11, 10)

test "l with :default, :short, :long and a pattern in en and ja" do
  reset_i18n
  # en: time.formats default "%a, %d %b %Y %H:%M:%S %z", short "%d %b %H:%M",
  # long "%B %d, %Y %H:%M"; date.formats "%Y-%m-%d", "%b %d", "%B %d, %Y".
  assert_equal "Tue, 10 Nov 2026 09:05:00 +0000", I18n.l(L_MORNING)
  assert_equal "Tue, 10 Nov 2026 09:05:00 +0000", I18n.l(L_MORNING, format: :default)
  assert_equal "10 Nov 09:05", I18n.l(L_MORNING, format: :short)
  assert_equal "November 10, 2026 09:05", I18n.l(L_MORNING, format: :long)
  assert_equal "2026-11-10", I18n.l(L_DAY)
  assert_equal "Nov 10", I18n.l(L_DAY, format: :short)
  assert_equal "November 10, 2026", I18n.l(L_DAY, format: :long)
  # ja (rails-i18n's ja.yml): time.formats default
  # "%Y年%m月%d日(%a) %H時%M分%S秒 %z", short "%m/%d %H:%M", long
  # "%Y/%m/%d %H:%M"; date.formats "%Y/%m/%d", "%m/%d", "%Y年%m月%d日(%a)";
  # each directive expanded by hand (%a of a Tuesday is 火).
  assert_equal "2026/11/10 09:05", I18n.l(L_MORNING, format: :long, locale: :ja)
  assert_equal "11/10 09:05", I18n.l(L_MORNING, format: :short, locale: :ja)
  assert_equal "2026年11月10日(火) 09時05分00秒 +0000", I18n.l(L_MORNING, locale: :ja)
  assert_equal "2026/11/10", I18n.l(L_DAY, locale: "ja")
  assert_equal "11/10", I18n.l(L_DAY, format: :short, locale: :ja)
  assert_equal "2026年11月10日(火)", I18n.l(L_DAY, format: :long, locale: :ja)
  # The thread's locale answers when there is no locale:.
  I18n.locale = :ja
  assert_equal "2026/11/10", I18n.l(L_DAY)
  assert_equal "2026/11/10 09:05", I18n.localize(L_MORNING, format: :long)
  # A pattern: the names are the dictionary's; %p upper-cased and %P
  # lower-cased as the i18n gem does (ja's 午前 / 午後 have no case).
  assert_equal "火 午前", I18n.l(L_MORNING, format: "%a %p")
  assert_equal "火曜日 午後 午後", I18n.l(L_AFTERNOON, format: "%A %p %P")
  I18n.locale = :en
  assert_equal "Tue Tuesday Nov November AM am", I18n.l(L_MORNING, format: "%a %A %b %B %p %P")
  assert_equal "PM pm 3:30:07", I18n.l(L_AFTERNOON, format: "%p %P %-I:%M:%S")
  # %^ upper-cases a name; %% stays a literal; the other directives are
  # strftime's (%y %e %z %-d %-m among them).
  assert_equal "TUE NOVEMBER %a %% 26 10 +0000 10 11", I18n.l(L_MORNING, format: "%^a %^B %%a %%%% %y %e %z %-d %-m")
  assert_equal "Tuesday, November 10", I18n.l(L_DAY, format: "%A, %B %-d")
  # A Date has no hour: %p and %P are empty, as in the i18n gem.
  assert_equal "[][]", I18n.l(L_DAY, format: "[%p][%P]")
  # The application's list answers before the bundled one (TestLocales:
  # ja.date.abbr_month_names is ["", "一月", "二月"]); an index past the
  # end of that list leaves the directive to strftime.
  assert_equal "一月 2日", I18n.l(Date.new(2026, 1, 2), format: "%b %-d日", locale: :ja)
  assert_equal "Nov", I18n.l(L_DAY, format: "%b", locale: :ja)
end

test "l refuses what it cannot format" do
  reset_i18n
  msg = assert_raises("ArgumentError") { I18n.l(5) }
  assert_equal "l: expected a Time or a Date (got Integer)", msg
  msg = assert_raises("ArgumentError") { I18n.l("2026-11-10") }
  assert_equal "l: expected a Time or a Date (got String)", msg
  msg = assert_raises("I18n::MissingTranslationData") { I18n.l(L_MORNING, format: :nope) }
  assert_equal "translation missing: en.time.formats.nope", msg
  msg = assert_raises("I18n::MissingTranslationData") { I18n.l(L_DAY, format: :nope, locale: :ja) }
  assert_equal "translation missing: ja.date.formats.nope", msg
  msg = assert_raises("ArgumentError") { I18n.l(L_MORNING, format: "%Y %Q") }
  assert_equal "l format: unknown directive %Q in \"%Y %Q\"", msg
  msg = assert_raises("ArgumentError") { I18n.l(L_MORNING, format: 3) }
  assert_equal "l: format: must be a Symbol or a String (got Integer)", msg
  msg = assert_raises("I18n::InvalidLocale") { I18n.l(L_DAY, locale: :xx) }
  assert_equal "\"xx\" is not an available locale", msg
end

test "l renders a Time in Time.zone, or once in zone:; a Date as it is" do
  reset_i18n
  t = Time.utc(2026, 11, 11, 20)
  ZoneSwap.during("Asia/Tokyo") do
    assert_equal "05:00 JST", I18n.l(t, format: "%H:%M %Z")
    assert_equal "15:00", I18n.l(t, format: "%H:%M", zone: "America/New_York")
    assert_equal "2026-11-11", I18n.l(Date.new(2026, 11, 11))
    assert_equal "2026-11-11", I18n.l(Date.new(2026, 11, 11), zone: "America/New_York")
    # The day and month names and %p are the zone's wall clock's: Thursday
    # morning in Tokyo, Wednesday afternoon in New York.
    assert_equal "Thu, 12 Nov 2026 05:00:00 +0900", I18n.l(t)
    assert_equal "Thursday AM +09:00 1794427200", I18n.l(t, format: "%A %p %:z %s")
    assert_equal "2026年11月12日(木) 05時00分00秒 +0900", I18n.l(t, locale: :ja)
    assert_equal "Wednesday PM -0500 EST", I18n.l(t, format: "%A %p %z %Z", zone: "America/New_York")
    # A Time that carries an offset of its own keeps it, unless zone: is given.
    k = t.getlocal("-05:30")
    assert_equal "14:30 -0530", I18n.l(k, format: "%H:%M %z")
    assert_equal "05:00 +0900 JST", I18n.l(k, format: "%H:%M %z %Z", zone: "Asia/Tokyo")
  end
  # Back in UTC every format is as before.
  assert_equal "Wed, 11 Nov 2026 20:00:00 +0000", I18n.l(t)
  assert_equal "20:00 UTC", I18n.l(t, format: "%H:%M %Z")
  assert_equal "05:00 JST", I18n.l(t, format: "%H:%M %Z", zone: "Asia/Tokyo")
  msg = assert_raises("ArgumentError") { I18n.l(t, zone: "Mars/Base") }
  assert_equal "unknown time zone \"Mars/Base\"", msg
end

test "every bundled date and time format formats in every bundled locale" do
  reset_i18n
  seen = Array.new(0) { "" }
  ["en", "ja"].each do |loc|
    path = "cybertrain/locales/#{loc}.yml"
    Cybertrain::Gen::LocaleYaml.parse(File.read(path), path).each do |entry|
      key = entry.entry_key
      date = key.start_with?("#{loc}.date.formats.")
      next unless date || key.start_with?("#{loc}.time.formats.")

      dot = key.rindex(".").to_i
      name = key[dot + 1, key.size - dot - 1].to_s
      text = date ? I18n.l(L_DAY, format: name.to_sym, locale: loc) : I18n.l(L_AFTERNOON, format: name.to_sym, locale: loc)
      # Every directive was expanded: no "%" is left, and the day is there.
      assert !text.include?("%"), "#{key} left a directive: #{text}"
      assert text.include?("10"), "#{key} gave #{text}"
      seen << key
    end
  end
  assert_equal "en.date.formats.default en.date.formats.long en.date.formats.short en.time.formats.default " \
               "en.time.formats.long en.time.formats.short ja.date.formats.default ja.date.formats.long " \
               "ja.date.formats.short ja.time.formats.default ja.time.formats.long ja.time.formats.short",
               seen.sort.join(" ")
end

# The keys an application's authentication looks up (`cybertrain generate
# authentication`, of the package cybertrain-authentication, wrote its
# screens and mails). The texts are the framework's dictionaries', not the
# application's, so a key taken out here breaks applications that exist.

# A bundled text at key, or the `other` form of a plural one
# (errors.template.header is one/other in en).
def bundled(locale, key)
  text = Cybertrain::BundledLocales.lookup("#{locale}.#{key}")
  text = Cybertrain::BundledLocales.lookup("#{locale}.#{key}.other") if text.nil?
  text
end

def assert_bundled(keys)
  keys.each do |key|
    refute bundled("en", key).nil?, "en.#{key}"
    refute bundled("ja", key).nil?, "ja.#{key}"
  end
end

# The password reset's keys, in both modes: its form labels are
# the User model's attribute names.
AUTH_RESET_KEYS = ["activerecord.attributes.user.email_address", "activerecord.attributes.user.password",
                   "activerecord.attributes.user.password_confirmation"]
AUTH_RESET_TAIL_KEYS = ["mail.password_reset.greeting", "mail.password_reset.ignore", "mail.password_reset.intro",
                        "mail.password_reset.link",
                        "passwords.create.rate_limited", "passwords.create.sent", "passwords.edit.invalid",
                        "passwords.edit.submit", "passwords.edit.title", "passwords.new.sign_in", "passwords.new.submit",
                        "passwords.new.title", "passwords.update.updated", "passwords_mailer.reset.subject"]
# The account page's keys, in both modes.
AUTH_ACCOUNT_KEYS = ["accounts.destroy.deleted", "accounts.destroy.not_deleted", "accounts.destroy.wrong_password", "accounts.edit.delete",
                     "accounts.edit.delete_intro", "accounts.edit.delete_title", "accounts.edit.model",
                     "accounts.edit.new_password", "accounts.edit.password_hint", "accounts.edit.submit",
                     "accounts.edit.title", "accounts.update.rate_limited", "accounts.update.updated",
                     "accounts.update.wrong_password", "activerecord.attributes.user.current_password"]
AUTH_KEYS = (AUTH_ACCOUNT_KEYS + AUTH_RESET_KEYS).sort + ["errors.template.header"] + AUTH_RESET_TAIL_KEYS +
            ["registrations.create.rate_limited", "registrations.create.welcome", "registrations.new.model", "registrations.new.sign_in",
             "registrations.new.submit", "registrations.new.title",
             "sessions.create.invalid", "sessions.create.rate_limited", "sessions.destroy.signed_out",
             "sessions.nav.account", "sessions.nav.sign_in", "sessions.nav.sign_out",
             "sessions.new.email_address", "sessions.new.forgot_password", "sessions.new.password", "sessions.new.remember_me",
             "sessions.new.sign_up", "sessions.new.submit", "sessions.new.title"] +
            # The messages of the generated User's validations.
            ["errors.messages.blank", "errors.messages.confirmation", "errors.messages.invalid", "errors.messages.taken",
             "errors.messages.too_short"]

# What --confirmable adds.
AUTH_CONFIRM_KEYS = ["accounts.cancel_email_change.cancelled", "accounts.edit.cancel_pending", "accounts.edit.pending", "accounts.update.confirm",
                     "confirmations.create.rate_limited", "confirmations.create.sent", "confirmations.new.intro",
                     "confirmations.new.sign_in", "confirmations.new.submit", "confirmations.new.title",
                     "confirmations.show.confirmed", "confirmations.show.invalid", "confirmations.show.taken",
                     "confirmations_mailer.confirmation_instructions.subject",
                     "mail.confirmation.greeting", "mail.confirmation.ignore", "mail.confirmation.intro", "mail.confirmation.link",
                     "registrations.create.confirm", "sessions.create.unconfirmed", "sessions.new.confirmation"]

# --invite-only's, in place of the registrations'.
AUTH_SETUP_KEYS = ["setup.create.welcome", "setup.new.intro", "setup.new.model", "setup.new.submit", "setup.new.title"]

test "the texts of an application's authentication are in the en and ja dictionaries" do
  assert_bundled(AUTH_KEYS)
  assert_equal "Sign in", bundled("en", "sessions.new.title")
  assert_equal "ログイン", bundled("ja", "sessions.new.title")
  assert_equal "Try another email address or password.", bundled("en", "sessions.create.invalid")
  assert_equal "Try again later.", bundled("en", "sessions.create.rate_limited")
  assert_equal "Keep me signed in", bundled("en", "sessions.new.remember_me")
  assert_equal "ログインしたままにする", bundled("ja", "sessions.new.remember_me")
  assert_equal "You have been signed out.", bundled("en", "sessions.destroy.signed_out")
  assert_equal "Welcome! You have signed up.", bundled("en", "registrations.create.welcome")
  assert_equal "Try again later.", bundled("en", "registrations.create.rate_limited")
  assert_equal "しばらくしてからもう一度お試しください。", bundled("ja", "registrations.create.rate_limited")
  # The reset's texts (D16's answer is the same for any address).
  assert_equal "If that address is registered, a link to reset the password was sent to it.", bundled("en", "passwords.create.sent")
  assert_equal "そのメールアドレスが登録されていれば、パスワードを再設定するリンクを送りました。", bundled("ja", "passwords.create.sent")
  assert_equal "Reset your password", bundled("en", "passwords_mailer.reset.subject")
  assert_equal "パスワードの再設定", bundled("ja", "passwords_mailer.reset.subject")
  assert_equal "Forgot your password?", bundled("en", "sessions.new.forgot_password")
  assert_equal "That password reset link is invalid or has expired.", bundled("en", "passwords.edit.invalid")
  assert_equal "Your password has been reset. Sign in with the new one.", bundled("en", "passwords.update.updated")
  assert_equal "Hello %{email_address},", bundled("en", "mail.password_reset.greeting")
  assert_equal "Try again later.", bundled("en", "passwords.create.rate_limited")
  # The form labels of User come from activerecord.attributes.user.
  assert_equal "Email address", bundled("en", "activerecord.attributes.user.email_address")
  assert_equal "メールアドレス", bundled("ja", "activerecord.attributes.user.email_address")
  assert_equal "パスワード（確認用）", bundled("ja", "activerecord.attributes.user.password_confirmation")
  # The account page's texts.
  assert_equal "Account", bundled("en", "accounts.edit.title")
  assert_equal "アカウント", bundled("ja", "accounts.edit.title")
  assert_equal "Account", bundled("en", "sessions.nav.account")
  assert_equal "アカウント", bundled("ja", "sessions.nav.account")
  assert_equal "Current password", bundled("en", "activerecord.attributes.user.current_password")
  assert_equal "現在のパスワード", bundled("ja", "activerecord.attributes.user.current_password")
  assert_equal "That is not your current password.", bundled("en", "accounts.update.wrong_password")
  assert_equal "現在のパスワードが違います。", bundled("ja", "accounts.update.wrong_password")
  assert_equal bundled("en", "accounts.update.wrong_password"), bundled("en", "accounts.destroy.wrong_password")
  assert_equal bundled("ja", "accounts.update.wrong_password"), bundled("ja", "accounts.destroy.wrong_password")
  assert_equal "Your account has been updated.", bundled("en", "accounts.update.updated")
  assert_equal "アカウントを更新しました。", bundled("ja", "accounts.update.updated")
  assert_equal "Your account has been deleted.", bundled("en", "accounts.destroy.deleted")
  assert_equal "アカウントを削除しました。", bundled("ja", "accounts.destroy.deleted")
  assert_equal "Try again later.", bundled("en", "accounts.update.rate_limited")
  assert_equal "Delete account", bundled("en", "accounts.edit.delete")
  assert_equal "アカウントを削除する", bundled("ja", "accounts.edit.delete")
  assert_equal "Your account could not be deleted. Nothing has changed.", bundled("en", "accounts.destroy.not_deleted")
  assert_equal "アカウントを削除できませんでした。何も変更していません。", bundled("ja", "accounts.destroy.not_deleted")
end

test "the texts that --confirmable and --invite-only add are in both dictionaries" do
  assert_bundled(AUTH_CONFIRM_KEYS)
  # Texts the generated tests assert (confirmations_controller_test.rb, accounts_controller_test.rb).
  assert_equal "Confirm your email address first: open the link in the mail we sent you.", bundled("en", "sessions.create.unconfirmed")
  assert_equal "先にメールアドレスを確認してください。お送りしたメールのリンクを開いてください。", bundled("ja", "sessions.create.unconfirmed")
  # Not the wrong-password message: shown only once the password is right.
  refute bundled("en", "sessions.create.unconfirmed") == bundled("en", "sessions.create.invalid")
  assert_equal "Send the confirmation link again", bundled("en", "sessions.new.confirmation")
  assert_equal "Send the confirmation link again", bundled("en", "confirmations.new.title")
  assert_equal "If that address is registered and not confirmed yet, a link to confirm it was sent to it.", bundled("en", "confirmations.create.sent")
  assert_equal "そのメールアドレスが登録されていて未確認であれば、確認用のリンクを送りました。", bundled("ja", "confirmations.create.sent")
  assert_equal "Your email address has been confirmed.", bundled("en", "confirmations.show.confirmed")
  assert_equal "メールアドレスを確認しました。", bundled("ja", "confirmations.show.confirmed")
  assert_equal "That confirmation link is invalid or has expired.", bundled("en", "confirmations.show.invalid")
  assert_equal "That email address belongs to another account now, so it was not changed.", bundled("en", "confirmations.show.taken")
  assert_equal "Try again later.", bundled("en", "confirmations.create.rate_limited")
  assert_equal "Confirm your email address", bundled("en", "confirmations_mailer.confirmation_instructions.subject")
  assert_equal "メールアドレスの確認", bundled("ja", "confirmations_mailer.confirmation_instructions.subject")
  assert_equal "Hello %{email_address},", bundled("en", "mail.confirmation.greeting")
  assert_equal "Open this link within the next 3 days to confirm your email address:", bundled("en", "mail.confirmation.intro")
  assert_equal "If you did not ask for this, ignore this mail: nothing changes.", bundled("en", "mail.confirmation.ignore")
  assert_equal "Confirm my email address", bundled("en", "mail.confirmation.link")
  assert_equal "Welcome! A link to confirm your email address was sent to it. Open it, then sign in.", bundled("en", "registrations.create.confirm")
  assert_equal "A link to confirm the new address was sent to it. The address changes once the link is opened.", bundled("en", "accounts.update.confirm")
  assert_equal "Waiting for confirmation: %{email_address}", bundled("en", "accounts.edit.pending")
  assert_equal "確認待ち: %{email_address}", bundled("ja", "accounts.edit.pending")
  assert_equal "Cancel this change", bundled("en", "accounts.edit.cancel_pending")
  assert_equal "この変更を取り消す", bundled("ja", "accounts.edit.cancel_pending")
  assert_equal "The change of address was cancelled; its link no longer works.", bundled("en", "accounts.cancel_email_change.cancelled")
  assert_equal "メールアドレスの変更を取り消しました。リンクはもう使えません。", bundled("ja", "accounts.cancel_email_change.cancelled")
  assert_bundled(AUTH_SETUP_KEYS)
  assert_equal "Set up", bundled("en", "setup.new.title")
  assert_equal "Welcome! Your account has been created.", bundled("en", "setup.create.welcome")
end

Cybertrain::Test.run!
