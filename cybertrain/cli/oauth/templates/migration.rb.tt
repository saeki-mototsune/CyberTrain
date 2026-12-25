class CreateIdentities < Cybertrain::Migration::Base
  def change
    create_table "identities" do |t|
      t.references :user
      t.string "provider", null: false
      t.string "uid", null: false
      t.timestamps
    end
    add_index "identities", ["provider", "uid"], unique: true
  end
end
