# Stands for the model `cybertrain generate agent_tokens` writes: one token.
class AgentToken
  def self.grant_for(raw)
    raw == "ctat_known" ? Cybertrain::Agent::Grant.new(3, 7, "laptop") : nil
  end
end
