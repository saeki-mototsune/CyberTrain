# Has an `etag` line beside its parent's.
class EtagKidsController < EtagsController
  etag { params[:kid] }
end
