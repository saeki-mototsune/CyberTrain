require "cybertrain/db/sqlite"
require "cybertrain/db/migrator"
require "cybertrain/test"

# Migration::Base#encrypt_column and #decrypt_column (docs/design.md
# D110): the values a column already holds, encrypted as a model that
# `encrypts` it stores them, by the migrator on its own connection and in
# the version's transaction; running either again changes nothing,
# `change` rolls back by decrypting, and both stop before reading a row
# when CYBERTRAIN_ENCRYPTION_KEY is not set.
#
# This program links SQLite through FFI, so it cannot run under CRuby: its
# snapshot comes from the compiled binary (spikes/NOTES.md rule 23).

CONFIG = Cybertrain.config
KEY = "8f1e2d3c4b5a69788796a5b4c3d2e1f00f1e2d3c4b5a69788796a5b4c3d2e1f0"
CONFIG.encryption_key = KEY

class CreateApiKeys < Cybertrain::Migration::Base
  def change
    create_table "api_keys" do |t|
      t.string "key_id", null: false
      t.text "secret"
    end
  end
end

# The rows written before the model declared `encrypts :secret`.
class SeedApiKeys < Cybertrain::Migration::Base
  def up
    execute "INSERT INTO api_keys (key_id, secret) VALUES ('k1', 'secret-one'), ('k2', 'secret-two'), ('k3', NULL), ('k4', '')"
  end

  def down
    execute "DELETE FROM api_keys"
  end
end

class EncryptApiKeySecrets < Cybertrain::Migration::Base
  def change
    encrypt_column :api_keys, :secret
  end
end

# The same step written up and down, as the issue writes it.
class EncryptApiKeySecretsAgain < Cybertrain::Migration::Base
  def up
    encrypt_column "api_keys", "secret"
  end

  def down
    decrypt_column "api_keys", "secret"
  end
end

def seeded
  [["20261128000001", CreateApiKeys.new], ["20261128000002", SeedApiKeys.new]]
end

def with_encrypt
  list = seeded
  list << ["20261128000008", EncryptApiKeySecrets.new]
  list
end

def with_both
  list = with_encrypt
  list << ["20261128000009", EncryptApiKeySecretsAgain.new]
  list
end

def quiet_migrator(connection)
  migrator = Cybertrain::DB::Migrator.new(connection)
  migrator.quiet!
  migrator
end

def secrets(connection)
  rows = connection.execute("SELECT key_id, secret FROM api_keys ORDER BY key_id")
  rows.map { |r| r["secret"].nil? ? "NULL" : r["secret"].to_s }
end

test "encrypt_column records an operation that change reverses with decrypt_column" do
  migration = EncryptApiKeySecrets.new
  migration.up
  op = migration.operations__migration[0]
  assert_equal :encrypt_column, op.kind
  assert_equal "api_keys", op.table_text
  assert_equal "secret", op.name
  migration.down
  assert_equal :decrypt_column, migration.operations__migration[0].kind
  assert_equal "api_keys", migration.operations__migration[0].table_text
  assert_equal "secret", migration.operations__migration[0].name
end

test "migrating encrypts the plain values; NULL and empty values stay as they are" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  assert_equal 3, quiet_migrator(connection).migrate(with_encrypt)
  values = secrets(connection)
  assert values[0].start_with?("1:")
  assert values[1].start_with?("1:")
  assert_equal ["NULL", ""], values[2, 2]
  assert_equal "secret-one", Cybertrain::Crypto.decrypt(values[0])
  assert_equal "secret-two", Cybertrain::Crypto.decrypt(values[1])
end

test "encrypting again changes nothing, and decrypting leaves plain values alone" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = quiet_migrator(connection)
  migrator.migrate(with_encrypt)
  first = secrets(connection)
  assert_equal 1, migrator.migrate(with_both)
  assert_equal first, secrets(connection)
  connection.execute("INSERT INTO api_keys (key_id, secret) VALUES ('k5', 'secret-five')")
  # The up/down form's rollback decrypts the payloads; k5 was plain.
  assert_equal 1, migrator.rollback(with_both)
  assert_equal ["secret-one", "secret-two", "NULL", "", "secret-five"], secrets(connection)
  # So does the second rollback (change's inverse): nothing is left to decrypt.
  assert_equal 1, migrator.rollback(with_both)
  assert_equal ["secret-one", "secret-two", "NULL", "", "secret-five"], secrets(connection)
end

test "rolling back change decrypts, and migrating again encrypts" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = quiet_migrator(connection)
  migrator.migrate(with_encrypt)
  assert_equal 1, migrator.rollback(with_encrypt)
  assert_equal ["secret-one", "secret-two", "NULL", ""], secrets(connection)
  assert_equal 1, migrator.migrate(with_encrypt)
  assert_equal "secret-one", Cybertrain::Crypto.decrypt(secrets(connection)[0])
end

test "without CYBERTRAIN_ENCRYPTION_KEY the version stops before reading a row and rolls back" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = quiet_migrator(connection)
  migrator.migrate(seeded)
  CONFIG.encryption_key = ""
  message = assert_raises("DB::Error") { migrator.migrate(with_encrypt) }
  CONFIG.encryption_key = KEY
  assert_equal "encrypt_column api_keys.secret: CYBERTRAIN_ENCRYPTION_KEY is not set; set it to the key the application " \
               "encrypts with (a new one: `cybertrain secret --hex`)", message
  assert_equal ["secret-one", "secret-two", "NULL", ""], secrets(connection)
  assert_equal ["20261128000001", "20261128000002"], migrator.applied_versions
end

test "a payload that does not decrypt names its row, and the version rolls back" do
  connection = Cybertrain::DB::Connection.new(":memory:")
  migrator = quiet_migrator(connection)
  migrator.migrate(with_encrypt)
  connection.execute("UPDATE api_keys SET secret = '1:@@@@' WHERE key_id = 'k2'")
  message = assert_raises("DB::Error") { migrator.rollback(with_encrypt) }
  id = Cybertrain::Cast.int(connection.execute("SELECT id FROM api_keys WHERE key_id = 'k2'")[0]["id"])
  assert_equal "decrypt_column api_keys.secret: the value of id #{id} does not decrypt: encrypted payload is not valid Base64", message
  # k1, decrypted before k2 failed, is a payload again.
  assert secrets(connection)[0].start_with?("1:")
  assert_equal 3, migrator.applied_versions.size
end

Cybertrain::Test.run!
