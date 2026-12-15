class Blog
  has_many :posts

  after_touch { |blog| TOUCH_LOG << "blog #{blog.id} touched" }
end
