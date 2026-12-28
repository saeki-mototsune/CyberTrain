class MdAuthor
  has_many(
    :md_posts,
    dependent: :nullify,
  )
end
