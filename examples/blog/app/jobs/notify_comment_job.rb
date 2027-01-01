# Runs after a comment is saved (CommentsController#create enqueues it with
# NotifyCommentJob.perform_later), on a job thread of the process that runs
# jobs (`./blog worker`, or `./blog server` unless CYBERTRAIN_WORKER=0), not
# in the request. It logs the comment; a real app would send a mail here.
# Its log lines carry `[NotifyCommentJob <job id>]` and the id of the request
# that enqueued it.
#
# The row holds the comment's GlobalID, and the worker finds the comment
# again before `perform`. Two policies, for two kinds of failure:
# - The comment was deleted before the job ran: ApplicationJob discards the
#   job at once (the row becomes `discarded`; reported once).
# - Anything else (the database busy or unreachable) may pass: the job runs
#   again 30 seconds later, three attempts in all, then the row is `failed`
#   for the jobs page. Every failed attempt is logged and reported, but a
#   report identical to one made in the last 60 seconds (same class,
#   message and job) is not sent again.
class NotifyCommentJob < ApplicationJob
  retry_on StandardError, wait: 30, attempts: 3
  # Of the policies that match an error the last declared is used, and a
  # job's own come after ApplicationJob's: without this line the one above
  # would take DeserializationError, a StandardError too.
  discard_on ActiveJob::DeserializationError

  def perform(comment)
    Cybertrain.logger.info("new comment #{comment.id} on article #{comment.article_id}")
  end
end
