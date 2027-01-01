# Jobs as Rails writes them (docs/design.md D290): a class named inside a
# model, records and keywords as arguments, a default that `perform` itself
# evaluates, and what a deleted record raises.
SHARE_LOG = Array.new(0) { "" }

class ShareApplicationJob < ActiveJob::Base
  discard_on ActiveJob::DeserializationError
end

class Post::ShareJob < ShareApplicationJob
  def perform(post, comment = post.comments.first, *days,
              by:, at: days.size + 1, **options)
    SHARE_LOG << "#{post.title} #{comment.nil? ? "none" : comment.body} #{days.map { |day| day.to_s }.join(",")} " \
                 "#{by.inspect} #{at.inspect} #{options.size} #{executions}"
    options.size
  end
end

class Post::ReshareJob < Post::ShareJob
end

# A Hash of its own keys, a range and a list of records.
class TallyJob < ActiveJob::Base
  retry_on StandardError, wait: 5, attempts: 2

  def perform(counts, posts: [])
    SHARE_LOG << "#{counts[:since].inspect} #{counts["kind"].inspect} #{counts[:range].inspect} #{posts.map { |post| post.title }.join(",")}"
  end
end

class SweepJob < ActiveJob::Base
  def perform
    SHARE_LOG << "sweep"
  end
end
