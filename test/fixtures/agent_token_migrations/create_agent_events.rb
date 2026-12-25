class CreateAgentEvents < Cybertrain::Migration::Base
  def change
    # No foreign keys: a line stays when its token or user is deleted.
    create_table "agent_events" do |t|
      t.integer "agent_token_id", null: false
      t.string "token_name", null: false
      t.integer "user_id", null: false
      t.string "tool_name", null: false
      t.string "tool_route", null: false
      t.string "record_key", null: false
      t.text "argument_names", null: false
      t.string "result", null: false
      t.integer "status", null: false
      t.string "request_id", null: false
      t.string "ip_address", null: false
      t.datetime "finished_at"
      t.timestamps
    end
    add_index "agent_events", ["created_at"]
  end
end
