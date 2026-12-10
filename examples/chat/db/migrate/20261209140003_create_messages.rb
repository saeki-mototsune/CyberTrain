class CreateMessages < Cybertrain::Migration::Base
  def change
    create_table "messages" do |t|
      t.references :room, on_delete: :cascade
      t.references :user
      t.text "body", null: false
      t.timestamps
    end
    add_index "messages", ["room_id", "id"]
  end
end
