class CreatePostsPhotosAndTags < ActiveRecord::Migration[8.1]
  def change
    create_table :posts do |t|
      t.references :shop, null: false, foreign_key: { on_delete: :cascade }
      t.string :title, null: false

      t.timestamps
    end
    create_table :photos do |t|
      t.string :url, null: false

      t.timestamps
    end
    create_table :tags do |t|
      t.string :name, null: false
    end
    create_join_table :posts, :tags do |t|
      t.index [:post_id, :tag_id], unique: true
    end
  end
end
