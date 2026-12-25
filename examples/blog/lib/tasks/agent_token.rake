# Agent tokens from the server's shell (cybertrain generate agent_tokens),
# without the owner's password: whoever may run this has the database.
#
#   ./blog agent_token:issue ann@example.com "nightly report" 30
#   ./blog agent_token:list ann@example.com
#   ./blog agent_token:revoke 12
#   ./blog agent_token:prune 180
#
# Written by the generator; it is yours to change.
module AgentTokenCommand
  MAX_DAYS = 3650

  # `agent_token:issue EMAIL NAME [DAYS]`: the token is the last line
  # printed, and is never printed again. The exit status.
  def self.issue_token(email, name, given_days, extras)
    if email.nil? || name.nil? || !extras.empty?
      puts "usage: ./blog agent_token:issue EMAIL NAME [DAYS]"
      return 1
    end
    days = given_days.nil? ? AgentToken::DEFAULT_DAYS : AgentTokenCommand.days_from(given_days)
    if days < 1
      puts "error: DAYS is a number from 1 to #{MAX_DAYS}"
      return 1
    end
    user = AgentTokenCommand.user_with(email)
    return 1 if user.nil?

    issued = AgentToken.issue(user, name, days)
    raw = issued[1].to_s
    if raw.empty?
      checked = AgentToken.new(name: name.strip)
      checked.valid?
      checked.errors.full_messages.each { |message| puts "error: #{message}" }
      return 1
    end
    puts "issued to #{user.email_address} for #{days} days; it is not shown again:"
    puts raw
    0
  end

  # `agent_token:list EMAIL`: a line per token, the newest first.
  def self.list_tokens(email, extras)
    if email.nil? || !extras.empty?
      puts "usage: ./blog agent_token:list EMAIL"
      return 1
    end
    user = AgentTokenCommand.user_with(email)
    return 1 if user.nil?

    AgentToken.where(user_id: user.id).order(id: :desc).to_a.each do |token|
      puts AgentTokenCommand.line_of(token)
    end
    0
  end

  # "12 ctat_9Qz4... expires 2027-03-25, last used never: nightly report"
  def self.line_of(token)
    ends = token.expires_at
    used = token.last_used_at
    verb = token.expired? ? "expired" : "expires"
    last = used.nil? ? "never" : used.strftime("%Y-%m-%d")
    until_day = ends.nil? ? "" : ends.strftime("%Y-%m-%d")
    "#{token.id} #{token.token_prefix}... #{verb} #{until_day}, last used #{last}: #{token.name}"
  end

  # `agent_token:revoke ID`
  def self.revoke_token(id, extras)
    if id.nil? || !extras.empty?
      puts "usage: ./blog agent_token:revoke ID (agent_token:list prints the ids)"
      return 1
    end
    found = AgentToken.find_by(id: id.to_i)
    if found.nil?
      puts "error: no token #{id}"
      return 1
    end
    found.destroy
    puts "revoked #{found.id}: #{found.name}"
    0
  end

  # `agent_token:prune DAYS`: deletes the log's lines (AgentEvent) older
  # than that.
  def self.prune_events(given_days, extras)
    days = given_days.nil? ? 0 : AgentTokenCommand.days_from(given_days)
    if days < 1 || !extras.empty?
      puts "usage: ./blog agent_token:prune DAYS (a number from 1 to #{MAX_DAYS})"
      return 1
    end
    deleted = AgentEvent.where_sql("created_at < ?", [Time.current - days * 86_400]).delete_all
    puts "deleted #{deleted} agent events older than #{days} days"
    0
  end

  # The user with this address, or nil after printing that there is none.
  def self.user_with(email)
    address = User.normalize_email_address(email)
    user = User.find_by(email_address: address)
    puts "error: no user #{address}" if user.nil?
    user
  end

  # 0 for anything but a number from 1 to MAX_DAYS.
  def self.days_from(text)
    days = text.to_i
    days.to_s == text && days >= 1 && days <= MAX_DAYS ? days : 0
  end
end

namespace :agent_token do
  desc "Issue a token to the user with EMAIL, for 90 days or DAYS, and print it once"
  task :issue, [:email, :name, :days] do |_task, args|
    status = AgentTokenCommand.issue_token(args[:email], args[:name], args[:days], args.extras)
    exit(status) unless status.zero?
  end

  desc "List the tokens of the user with EMAIL"
  task :list, [:email] do |_task, args|
    status = AgentTokenCommand.list_tokens(args[:email], args.extras)
    exit(status) unless status.zero?
  end

  desc "Revoke the token with ID"
  task :revoke, [:id] do |_task, args|
    status = AgentTokenCommand.revoke_token(args[:id], args.extras)
    exit(status) unless status.zero?
  end

  desc "Delete the agent events older than DAYS"
  task :prune, [:days] do |_task, args|
    status = AgentTokenCommand.prune_events(args[:days], args.extras)
    exit(status) unless status.zero?
  end
end
