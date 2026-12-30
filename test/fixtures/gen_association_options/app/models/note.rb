class Note
  belongs_to :about, polymorphic: true, foreign_type: :about_kind, foreign_key: :about_key
end
