# cybertrain-test: standalone -- it loads MySQL's dialect, which would replace SQLite's in a program that has both (D143)
require "cybertrain/cli"
require "cybertrain/db/mysql/dialect"
require "cybertrain/db/mysql/ddl"
require "cybertrain/test"
require_relative "fixtures/agent_token_migrations/create_agent_tokens"
require_relative "fixtures/agent_token_migrations/create_agent_events"

# The tables of `cybertrain generate agent_tokens` as MySQL gets them: the
# statements its DDL makes of the generated migrations. No server is needed.
MIGRATIONS = File.expand_path("fixtures/agent_token_migrations", __dir__)

test "the migrations compiled here are the generator's" do
  assert_equal File.read("#{MIGRATIONS}/create_agent_tokens.rb"), Cybertrain::CLI::AgentTokens.tokens_migration
  assert_equal File.read("#{MIGRATIONS}/create_agent_events.rb"), Cybertrain::CLI::AgentTokens.events_migration
end

test "MySQL's statements for the two tables" do
  options = Cybertrain::DB::MySQL::DDL::TABLE_OPTIONS
  tokens = CreateAgentTokens.new
  tokens.up
  sql = tokens.operations.flat_map { |op| Cybertrain::DB::MySQL::DDL.statements(op) }
  assert_equal [
    "CREATE TABLE `agent_tokens` (`id` BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, `user_id` BIGINT NOT NULL, " \
    "`name` VARCHAR(255) NOT NULL, `token_digest` VARCHAR(255) NOT NULL, `token_prefix` VARCHAR(255) NOT NULL, " \
    "`expires_at` DATETIME(6) NOT NULL, `last_used_at` DATETIME(6), " \
    "`created_at` DATETIME(6) NOT NULL, `updated_at` DATETIME(6) NOT NULL, " \
    "KEY `index_agent_tokens_on_user_id` (`user_id`), " \
    "FOREIGN KEY (`user_id`) REFERENCES `users` (`id`) ON DELETE CASCADE)#{options}",
    "CREATE UNIQUE INDEX `index_agent_tokens_on_token_digest` ON `agent_tokens` (`token_digest`)"
  ], sql
  events = CreateAgentEvents.new
  events.up
  sql = events.operations.flat_map { |op| Cybertrain::DB::MySQL::DDL.statements(op) }
  assert_equal [
    "CREATE TABLE `agent_events` (`id` BIGINT NOT NULL AUTO_INCREMENT PRIMARY KEY, `agent_token_id` BIGINT NOT NULL, " \
    "`token_name` VARCHAR(255) NOT NULL, `user_id` BIGINT NOT NULL, `tool_name` VARCHAR(255) NOT NULL, " \
    "`tool_route` VARCHAR(255) NOT NULL, `record_key` VARCHAR(255) NOT NULL, `argument_names` MEDIUMTEXT NOT NULL, " \
    "`result` VARCHAR(255) NOT NULL, `status` INT NOT NULL, `request_id` VARCHAR(255) NOT NULL, " \
    "`ip_address` VARCHAR(255) NOT NULL, `finished_at` DATETIME(6), " \
    "`created_at` DATETIME(6) NOT NULL, `updated_at` DATETIME(6) NOT NULL)#{options}",
    "CREATE INDEX `index_agent_events_on_created_at` ON `agent_events` (`created_at`)"
  ], sql
end

Cybertrain::Test.run!
