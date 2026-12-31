class KeepTheFirstRaNote < ActiveRecord::Migration[7.1]
  def up
    kept = ActiveModel::Type::Boolean.new.cast("on") ? 1 : 0
    execute "INSERT INTO ra_notes (title, kept, created_at, updated_at) " \
            "VALUES ('first', #{kept}, '2026-01-02 00:00:00', '2026-01-02 00:00:00')"
  end

  def down
    execute "DELETE FROM ra_notes WHERE title = 'first'"
  end
end
