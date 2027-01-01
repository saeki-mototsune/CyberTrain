class CmCounter
  mattr_accessor :total, default: 0
  cattr_reader :started, instance_accessor: false, default: "yes"
  mattr_writer :hidden

  def self.count_up(by = 1)
    self.total += by
  end

  def self.hidden_size = @@hidden.to_s.size
end
