class CreateAgentTokens < Cybertrain::Migration::Base
  def change
    create_table "agent_tokens" do |t|
      # A deleted user's tokens go with the user.
      t.references :user, on_delete: :cascade
      t.string "name", null: false
      t.string "token_digest", null: false
      t.string "token_prefix", null: false
      t.datetime "expires_at", null: false
      t.datetime "last_used_at"
      t.timestamps
    end
    add_index "agent_tokens", ["token_digest"], unique: true
  end
end
