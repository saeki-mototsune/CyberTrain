# Every column type the models guide's takeover list names, in the ways a
# Rails 8.1 migration declares them.
class CreateShops < ActiveRecord::Migration[8.1]
  def change
    create_table :shops do |t|
      t.string :name, null: false, limit: 80
      t.string :code
      t.string :nickname, default: "", null: false
      t.text :notes
      t.decimal :balance, precision: 18, scale: 8
      t.decimal :fee, precision: 10, scale: 2, default: "0.0", null: false
      t.decimal :reserve, precision: 30, scale: 10
      t.decimal :ratio
      t.float :rating
      t.bigint :visits, default: 0, null: false
      t.json :settings, default: {}, null: false
      t.json :extra
      t.boolean :active, default: true, null: false
      t.boolean :verified
      t.date :opened_on
      t.time :opens_at
      t.datetime :last_sale_at
      t.datetime :archived_at, precision: nil
      t.binary :badge

      t.timestamps
    end
    add_index :shops, :code, unique: true, where: "archived_at IS NULL"
    add_index :shops, "lower(name)", name: "index_shops_on_lower_name"
    add_index :shops, [:active, :last_sale_at], order: { last_sale_at: :desc }
  end
end
