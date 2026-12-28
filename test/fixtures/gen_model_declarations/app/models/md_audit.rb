MD_LOG = Array.new(0) { "" }

# A callback object, as `before_save MdAudit.new` names one.
class MdAudit
  def before_save(record)
    MD_LOG << "audit #{record.read_attribute(:title)}"
  end

  def self.after_save(_record)
    MD_LOG << "audited 1"
  end
end
