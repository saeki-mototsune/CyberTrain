class KeyAlbum < Cybertrain::Model
  has_one_attached :cover
  has_many_attached :photos
  has_rich_text :notes
end
