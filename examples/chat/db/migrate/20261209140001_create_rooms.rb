class CreateRooms < Cybertrain::Migration::Base
  def change
    # kind: "open" (everyone is a member), "closed" (members chosen by
    # its creator) or "direct" (a conversation between the members, with
    # no name of its own).
    create_table "rooms" do |t|
      t.string "name", null: false, default: "''"
      t.string "kind", null: false, default: "'open'"
      t.integer "messages_count", null: false, default: "0"
      t.datetime "last_message_at"
      t.timestamps
    end
  end
end
