class CreateRaNotes < ActiveRecord::Migration[7.1]
  # Its change is not the migration's.
  Row = Struct.new(:title) do
    def change
      1
    end
  end

  def up
    create_table :ra_notes do |t|
      t.string :title, null: false, index: { unique: true }
      t.boolean :kept, null: false, default: false
      t.timestamps
    end
  end

  def down
    drop_table :ra_notes
  end
end
