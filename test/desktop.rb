require "tmpdir"
require "cybertrain/test"
require "cybertrain"
require_relative "support/file_tree"

# The parts of a desktop build (cybertrain/desktop.rb) that decide
# something, with directories of this test. This program is an ordinary
# build, in which none of it runs by itself; a desktop build that is
# started, started again, stopped and updated is script/cross-e2e desktop's.
DIR = File.realpath(Dir.mktmpdir("cybertrain-desktop"))
HOME = Dir.pwd
Desktop = Cybertrain::Desktop

at_exit do
  Dir.chdir(HOME)
  FileTree.remove(DIR)
end

# Two versions of an application: the second adds a table.
class DesktopNotes < Cybertrain::Migration::Base
  def change
    create_table(:notes) { |t| t.string :title }
  end
end

class DesktopTags < Cybertrain::Migration::Base
  def change
    create_table(:tags) { |t| t.string :name }
  end
end

class DesktopFailing < Cybertrain::Migration::Base
  def change
    execute "DROP TABLE not_there"
  end
end

def fresh(name)
  dir = "#{DIR}/#{name}"
  Desktop.enter(dir)
  dir
end

def config_here
  config = Cybertrain.config
  config.database_path = "storage/production.sqlite3"
  config
end

def rows(path, sql)
  connection = Cybertrain::DB::Connection.new(path)
  found = connection.execute(sql).map { |row| row["v"].to_s }
  connection.close
  found
end

test "an ordinary build is no desktop build" do
  refute Desktop.active?
  assert_equal "", Desktop.app_name
  Desktop.quit
end

test "the data directory is the system's place for one user's application data" do
  assert_equal "/Users/ann/Library/Application Support/blog", Desktop.data_directory("blog", true, "", "/Users/ann", "/x")
  assert_equal "/home/ann/.local/share/blog", Desktop.data_directory("blog", false, "", "/home/ann", "")
  assert_equal "/data/ann/blog", Desktop.data_directory("blog", false, "", "/home/ann", "/data/ann")
  # The specification: a relative XDG_DATA_HOME is not to be used.
  assert_equal "/home/ann/.local/share/blog", Desktop.data_directory("blog", false, "", "/home/ann", "data")
  assert_equal "", Desktop.data_directory("blog", false, "", "", "")
  assert_equal "/srv/a", Desktop.data_directory("blog", true, "/srv/a", "", "")
  assert_equal "#{Dir.pwd}/here", Desktop.data_directory("blog", false, "here", "/home/ann", "")
end

test "the options in front of a command are taken, the command stays" do
  argv = ["--data-dir", "/srv/a", "--no-browser", "db", "status", "--data-dir=x"]
  assert_equal "/srv/a", Desktop.take_options(argv)
  assert_equal ["db", "status", "--data-dir=x"], argv
  assert Desktop.option?("--no-browser")
  refute Desktop.option?("--stop")
  argv = ["--data-dir=/srv/b c"]
  assert_equal "/srv/b c", Desktop.take_options(argv)
  assert argv.empty?
  argv = ["--port", "1"]
  assert_equal "", Desktop.take_options(argv)
  assert_equal ["--port", "1"], argv
end

test "the data directory and the keys are the user's alone, and made once" do
  dir = "#{DIR}/first/deep"
  assert_equal "", Desktop.enter(dir)
  assert_equal dir, Dir.pwd
  assert_equal 0o700, File.stat(dir).mode & 0o777
  names = ["CYBERTRAIN_SECRET_KEY_BASE", "CYBERTRAIN_ENCRYPTION_KEY", "CYBERTRAIN_HOSTS"]
  saved = names.map { |name| ENV[name].to_s }
  names.each { |name| ENV.delete(name) }
  Desktop.set_defaults
  secret = ENV["CYBERTRAIN_SECRET_KEY_BASE"].to_s
  assert_equal Cybertrain::Config::SECRET_LENGTH, secret.size
  refute secret == ENV["CYBERTRAIN_ENCRYPTION_KEY"].to_s
  assert_equal "localhost,127.0.0.1", ENV["CYBERTRAIN_HOSTS"].to_s
  assert_equal 0o600, File.stat("secret_key").mode & 0o777
  assert_equal 0o600, File.stat("encryption_key").mode & 0o777
  ENV.delete("CYBERTRAIN_SECRET_KEY_BASE")
  ENV["CYBERTRAIN_HOSTS"] = "blog.test"
  Desktop.set_defaults
  assert_equal secret, ENV["CYBERTRAIN_SECRET_KEY_BASE"].to_s
  assert_equal "blog.test", ENV["CYBERTRAIN_HOSTS"].to_s
  names.each_with_index { |name, i| saved[i] == "" ? ENV.delete(name) : ENV[name] = saved[i] }
end

test "a directory that cannot be made is said" do
  File.write("#{DIR}/file", "")
  assert Desktop.enter("#{DIR}/file/blog").start_with?("cannot use #{DIR}/file/blog for the data: ")
end

test "the last port is taken again while it is free" do
  port = Desktop.bindable_port(0)
  assert port > 0
  assert_equal port, Desktop.choose_port("", port)
  server = TCPServer.new("127.0.0.1", port)
  other = Desktop.choose_port("", port)
  server.close
  assert other > 0
  refute port == other
  assert_equal 4321, Desktop.choose_port("4321", port)
end

test "two applications on one machine have cookies of two names" do
  assert_equal "_blog_session", Desktop.cookie_name("blog")
  assert_equal "_my_app_2-x_session", Desktop.cookie_name("my app=2-x".sub("=", " "))
end

test "a second start opens its own answer, with the server's query for the same page" do
  assert_equal "/setup?token=a", Desktop.same_page("/setup?token=a", "/setup?token=b")
  assert_equal "/", Desktop.same_page("/setup?token=a", "/")
  assert_equal "/", Desktop.same_page("/", "/")
  assert_equal "/", Desktop.page_to_open
  Desktop.first_page { "/setup" }
  assert_equal "/setup", Desktop.page_to_open
end

# Another process of the application is a second open file here: flock is per
# open file.
test "a start waits for the running one's address, and takes over when that one ends" do
  fresh("running")
  other = File.open(Desktop::LOCK_FILE, File::RDWR | File::CREAT, 0o600)
  assert_equal 0, other.flock(File::LOCK_EX | File::LOCK_NB)
  refute Desktop.take_lock
  server = TCPServer.new("127.0.0.1", 0)
  written = "http://127.0.0.1:#{server.addr[1]}\n2\n/\n10-20\n"
  File.write(Desktop::ADDRESS_FILE, written)
  assert_equal written, Desktop.running_address
  # The one that ends closes its port first: nobody is sent there.
  server.close
  ending = Thread.new do
    sleep 0.3
    other.close
  end
  assert_equal "", Desktop.running_address
  ending.join
  # It is this process's now.
  another = File.open(Desktop::LOCK_FILE, File::RDWR)
  refute another.flock(File::LOCK_EX | File::LOCK_NB) == 0
  another.close
end

test "the database is made, left alone when nothing is pending, and copied before an update" do
  fresh("update")
  config = config_here
  Cybertrain::Migration.register("20260101000000", DesktopNotes.new)
  assert_equal "", Desktop.bring_up_to_date(config)
  refute File.exist?("backups")
  assert_equal "", Desktop.bring_up_to_date(config)
  refute File.exist?("backups")

  connection = Cybertrain::DB::Connection.new(config.database_path)
  connection.execute("INSERT INTO notes (title) VALUES (?)", ["kept"])
  connection.close
  Cybertrain::Migration.register("20260201000000", DesktopTags.new)
  assert_equal "", Desktop.bring_up_to_date(config)
  assert_equal ["kept"], rows(config.database_path, "SELECT title AS v FROM notes")
  assert_equal ["2"], rows(config.database_path, "SELECT count(*) AS v FROM schema_migrations")
  copies = Dir.children("backups")
  assert_equal 1, copies.size
  copy = "backups/#{copies[0]}"
  assert_equal ["kept"], rows(copy, "SELECT title AS v FROM notes")
  assert_equal ["1"], rows(copy, "SELECT count(*) AS v FROM schema_migrations")
end

test "data of a newer version is left alone" do
  Dir.chdir("#{DIR}/update")
  config = config_here
  connection = Cybertrain::DB::Connection.new(config.database_path)
  connection.execute("INSERT INTO schema_migrations (version) VALUES (?)", ["20990101000000"])
  connection.close
  problem = Desktop.bring_up_to_date(config)
  assert problem.include?("newer version"), problem
  assert problem.include?("20990101000000"), problem
end

test "an applied version whose file was removed is no newer version" do
  assert_equal "", Desktop.newer_version(["1", "2", "3"], ["1", "3"])
  assert_equal "4", Desktop.newer_version(["1", "4"], ["1", "3"])
  assert_equal "", Desktop.newer_version([], ["1"])
  assert_equal "1", Desktop.newer_version(["1"], [])
end

test "a program from another file is another build" do
  refute Desktop.other_build?("http://127.0.0.1:1\n2\n/\n10-20\n", "10-20")
  assert Desktop.other_build?("http://127.0.0.1:1\n2\n/\n10-21\n", "10-20")
  refute Desktop.other_build?("http://127.0.0.1:1\n2\n/\n", "10-20")
  File.write("#{DIR}/program", "12345")
  refute Desktop.other_build?("http://127.0.0.1:1\n2\n/\n10-20\n", "")
  assert Desktop.build_of("#{DIR}/program").start_with?("5-")
  assert_equal "", Desktop.build_of("#{DIR}/no program")
end

test "a key file that holds something else is not replaced" do
  fresh("keys")
  File.write("encryption_key", "half a key\n")
  message = assert_raises("RuntimeError") { Desktop.key("encryption_key") }
  assert_includes message, "/encryption_key does not hold the key"
  assert_equal "half a key\n", File.read("encryption_key")
end

test "a first page that raises is /" do
  Desktop.first_page { raise "no such column" }
  assert_equal "/", Desktop.page_to_open
end

test "an update that fails says so and leaves the data" do
  fresh("failing")
  config = config_here
  Cybertrain::Migration.register("20260301000000", DesktopFailing.new)
  problem = Desktop.bring_up_to_date(config)
  assert problem.include?("could not be brought to this version"), problem
  assert_equal ["2"], rows(config.database_path, "SELECT count(*) AS v FROM schema_migrations")
  refute problem.include?("backups/"), problem
end

test "starting again after a failed update keeps the copy from before it" do
  Dir.chdir("#{DIR}/failing")
  config = config_here
  first = Desktop.bring_up_to_date(config)
  copies = Dir.children("backups").select { |name| name.end_with?(".sqlite3") }
  assert_equal 1, copies.size
  assert_includes first, "/failing/backups/#{copies[0]})"
  before = File.binread("backups/#{copies[0]}")
  6.times { Desktop.bring_up_to_date(config) }
  assert_equal copies, Dir.children("backups").select { |name| name.end_with?(".sqlite3") }
  assert_equal before, File.binread("backups/#{copies[0]}")
end
Cybertrain::Test.run!
