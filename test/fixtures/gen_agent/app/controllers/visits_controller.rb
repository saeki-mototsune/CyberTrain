class VisitsController < ApplicationController
  def create
    @visit = Visit.new(visit_params)
    @visit.save
    head 201
  end

  def update
    @visit = Visit.find(params[:id])
    @visit.update(visit_params)
    head 200
  end

  private

  def visit_params
    params.require(:visit).permit(:came_at, :created_at)
  end
end
