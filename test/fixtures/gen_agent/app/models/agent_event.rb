# Stands for the model `cybertrain generate agent_tokens` writes: it keeps
# its lines in memory.
class AgentEvent
  LINES = Array.new(0) { "" }

  def self.start(entry)
    LINES << "start #{entry.agent_tool} by #{entry.agent_token_name}"
    LINES.size
  end

  def self.finish(id, entry)
    LINES << "finish #{id} #{entry.agent_result} #{entry.agent_status}"
    nil
  end
end
