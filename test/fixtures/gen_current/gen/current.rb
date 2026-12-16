# What gen/concerns.rb ends with for app/models/current.rb (CurrentScan.emit).
class Current < Cybertrain::CurrentAttributes
  def self.user = Cybertrain::CurrentAttributes.read_value("Current.user")

  def self.user=(value)
    Cybertrain::CurrentAttributes.write_value("Current.user", value)
  end

  def self.request_id = Cybertrain::CurrentAttributes.read_value("Current.request_id")

  def self.request_id=(value)
    Cybertrain::CurrentAttributes.write_value("Current.request_id", value)
  end

  def self.account = Cybertrain::CurrentAttributes.read_value("Current.account")

  def self.account=(value)
    Cybertrain::CurrentAttributes.write_value("Current.account", value)
  end

  def self.reset
    Cybertrain::CurrentAttributes.clear_values(["Current.user", "Current.request_id", "Current.account"])
  end
end
