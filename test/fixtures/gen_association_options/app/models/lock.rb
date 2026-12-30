class Lock
  belongs_to :token, dependent: :destroy
  belongs_to :spare, class_name: "Token", dependent: :delete, optional: true
end
