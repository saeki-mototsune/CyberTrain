class TicketsController < ApplicationController
  def create
    @ticket = Ticket.new(ticket_params)
    @ticket.save
    head 201
  end

  def update
    @ticket = Ticket.find(params[:id])
    @ticket.update(ticket_params)
    head 200
  end

  private

  def ticket_params
    params.require(:ticket).permit(:status, :code, :note, :stage, :mood, :channel, :level, :priority, :seat, :rank,
                                   :amount, :urgent, :payload, :extras, :due_on, :opened_on, :closed_on, :terms,
                                   :starts_at, :ends_at, :source, :until_on, parcel_ids: [],
                                   tag_ids: [], receipt_attributes: [:id, :number, :ticket_id, :_destroy])
  end
end
