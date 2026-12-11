# users.role, as the original's User: member (0), administrator (1) or
# bot (2), in place of the admin flag and "has a bot_token" (User's
# `enum :role`). A bot keeps its token; its key is "<id>-<token>".
class ReplaceAdminWithRoleOnUsers < Cybertrain::Migration::Base
  def up
    add_column "users", "role", :integer, null: false, default: "0"
    execute "UPDATE users SET role = 1 WHERE admin = ?", [true]
    execute "UPDATE users SET role = 2 WHERE bot_token IS NOT NULL"
    remove_column "users", "admin"
  end

  def down
    add_column "users", "admin", :boolean, null: false, default: "false"
    execute "UPDATE users SET admin = ? WHERE role = 1", [true]
    remove_column "users", "role"
  end
end
