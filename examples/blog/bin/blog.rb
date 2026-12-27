require "cybertrain"
require "cybertrain/streams"
require "cybertrain/agent"
require_relative "../gen/views"      # embedded build: sets CYBERTRAIN_ENV=production by default
require_relative "../config/app"     # so it comes before the config
require_relative "../gen/app"
require_relative "../gen/migrations"

# Tasks: lib/tasks/*.rake (Rake's namespace, desc and task; `cybertrain
# generate task NAME ACTION` writes one), which gen/app.rb loads, run as
# `./blog NAME ARGS...` with Cybertrain::DB connected (pool of 1);
# `./blog -T` lists them.

# A job, to see which process runs jobs (README, "Deploying with Kamal"):
# `./blog touch 12` (lib/tasks/touch.rake) enqueues it from its own
# process, and `./blog worker` (or `./blog server`, unless
# CYBERTRAIN_WORKER=0) runs it and logs the article's title.
# A title is visitor-supplied text: a newline in it would start a line of
# its own in the log, so control characters are shown as spaces.
def log_text(text)
  out = +""
  text.each_char { |ch| out << (ch.ord < 32 || ch.ord == 127 ? " " : ch) }
  out
end

Cybertrain::Job.handle("touch") do |payload|
  article = Article.find_by(id: payload.to_i)
  title = article.nil? ? "(no such article)" : log_text(article.title.to_s)
  Cybertrain.logger.info("touch: article #{payload}: #{title}")
end

# A WARN line at boot while no user exists (cybertrain generate
# authentication --invite-only; UserCommand is in lib/tasks/user.rake). Not
# in a desktop build, which opens that page itself (below): its second start
# and its --stop come by here too, with a token the running server lacks.
UserCommand.warn_if_no_user if Cybertrain::Main.server?(ARGV) && !Cybertrain::Desktop.active?

# As a desktop application (`cybertrain build --desktop`) the blog opens the
# browser when it starts: on the page that makes the first user, until there
# is one.
Cybertrain::Desktop.first_page { User.all.exists? ? "/" : "/setup?token=#{SetupController.setup_token}" }

exit(Cybertrain::Main.run("blog", ARGV,
                          router: Gen::Routes.build(Cybertrain::Router.new),
                          url_resolver: Gen::Routes.url_resolver,
                          views: Gen::Views::SOURCES))
