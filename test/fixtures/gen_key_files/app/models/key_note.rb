class KeyNote < Cybertrain::Model
  has_one_attached :file
  has_rich_text :body
end
