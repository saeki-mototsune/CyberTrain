class AddNameAndBotTokenToUsers < Cybertrain::Migration::Base
  def change
    add_column "users", "name", :string, null: false, default: "''"
    # A bot is a user who posts through the bot API with this token
    # instead of signing in; people have none.
    add_column "users", "bot_token", :string
    add_index "users", ["bot_token"], unique: true
  end
end
