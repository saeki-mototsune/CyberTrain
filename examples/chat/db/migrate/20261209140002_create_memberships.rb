class CreateMemberships < Cybertrain::Migration::Base
  def change
    # involvement: "everything" (every message marks the room unread),
    # "mentions" (only a mention does), "nothing" (listed, never unread)
    # or "invisible" (left out of the sidebar).
    create_table "memberships" do |t|
      t.references :room, on_delete: :cascade
      t.references :user, on_delete: :cascade
      t.string "involvement", null: false, default: "'everything'"
      t.datetime "unread_at"
      t.timestamps
    end
    add_index "memberships", ["room_id", "user_id"], unique: true
  end
end
