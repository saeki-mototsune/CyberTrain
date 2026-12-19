class Guest < User
  validates_each :name do |record, attr, value|
    record.errors.add(attr, "must not be admin") if value == "admin"
  end

  def kind = "guest"
end
