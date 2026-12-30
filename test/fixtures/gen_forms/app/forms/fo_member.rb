class FoMember
  include ActiveModel::Model
  include FoNamed

  attr_accessor :id, :saved

  def persisted? = saved == true

  class Row
    include Comparable
  end
end
