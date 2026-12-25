class EventsController < ApplicationController
  def index
    head 200
  end

  def create
    @event = Event.new(event_params)
    @event.save
    head 201
  end

  def update
    @event = Event.find(params[:id])
    @event.update(event_params)
    head 200
  end

  def destroy
    head 204
  end

  private

  def event_params
    params.require(:event).permit(:name, :venue_id, :state, :seats, :rows, :score, :price, :open_to_all, :held_on,
                                  :doors_at, :extras, :notify, :nickname, slot_ids: [], labels: [],
                                  slots_attributes: [:id, :title, :minutes, :_destroy], badge_attributes: [:color],
                                  meta: [:source])
  end
end
