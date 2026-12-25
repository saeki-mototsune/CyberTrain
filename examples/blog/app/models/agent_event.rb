# The log of what programs did with a token (cybertrain generate
# agent_tokens): a line per call, written before the action runs and
# completed after it, refused calls too. It holds the names of the
# arguments a program sent, never their values, which may be personal
# data. A line outlives its token and its user; `agent_token:prune DAYS`
# deletes old ones. Columns and the Cybertrain::Model superclass come from
# gen/models/agent_event.rb.
#
# Written by the generator; it is yours to change.
class AgentEvent
  # What a string column holds of a text the caller had a hand in: MySQL
  # refuses a longer one.
  TEXT_LIMIT = 255
  NAMES_LIMIT = 5000

  # Writes the line of a call about to run (a Cybertrain::Agent::Entry)
  # and answers its id. A line that cannot be written raises, and then the
  # call does not run.
  def self.start(entry)
    line = AgentEvent.create!(
      agent_token_id: entry.agent_token_id, token_name: AgentEvent.limited(entry.agent_token_name),
      user_id: entry.agent_user_id, tool_name: AgentEvent.limited(entry.agent_tool),
      tool_route: AgentEvent.limited(entry.agent_route),
      record_key: AgentEvent.limited(entry.agent_record_id),
      argument_names: entry.agent_arguments[0, NAMES_LIMIT].to_s,
      result: AgentEvent.limited(entry.agent_result), status: entry.agent_status, request_id: AgentEvent.limited(entry.agent_request_id),
      ip_address: AgentEvent.limited(entry.agent_client_ip)
    )
    line.id
  end

  # Completes the line: what became of the call, and the record's id, which
  # a create has only now.
  def self.finish(id, entry)
    AgentEvent.where(id: id).update_all(
      record_key: AgentEvent.limited(entry.agent_record_id), result: AgentEvent.limited(entry.agent_result),
      status: entry.agent_status, finished_at: Time.current
    )
    nil
  end

  def self.limited(text) = text[0, TEXT_LIMIT].to_s
end
