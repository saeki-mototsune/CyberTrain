class CreateBoosts < Cybertrain::Migration::Base
  def change
    # A boost is a short reaction (an emoji or a word) on a message.
    create_table "boosts" do |t|
      t.references :message, on_delete: :cascade
      t.references :user, on_delete: :cascade
      t.string "content", null: false, limit: 16
      t.timestamps
    end
  end
end
