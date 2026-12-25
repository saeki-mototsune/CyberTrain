# The callback runs after the rules, and before the row is written.
class Visit
  before_create { |visit| visit.came_at = Time.at(0) if visit.came_at.nil? }
end
