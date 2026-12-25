class SearchesController < ApplicationController
  LIMIT = 50

  # GET /search?q=text: the newest messages containing text, in the
  # rooms the user is a member of.
  def index
    @query = params[:q].to_s.strip
    @results = []
    return nil if @query.empty?

    room_ids = Membership.where(user_id: @current_user.id).pluck_int(:room_id)
    found = Message.where(room_id: room_ids).where_like(:body, @query).order(id: :desc)
                   .limit(LIMIT).includes(:user, :room).to_a
    # Those of direct rooms with the rooms' members, which name them.
    direct_ids = found.select { |m| m.room.direct? }.map { |m| m.id }
    directs = Message.where(id: direct_ids).includes(:user, room: :users).to_a
    @results = (found.reject { |m| m.room.direct? } + directs).sort_by { |m| -m.id }
  end
end
