# An `etag` line of a concern, which its includers' ETags stand for too.
module Tenanted
  extend ActiveSupport::Concern

  included do
    etag { params[:tenant] }
  end
end
