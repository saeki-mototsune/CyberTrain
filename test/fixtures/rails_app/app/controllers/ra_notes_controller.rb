class RaNotesController < ApplicationController
  def show
    @note = RaNote.find(params[:id])
  end

  def create
    note = RaNote.create!(params.require(:ra_note).permit(:title))
    redirect_to ra_note_path(note)
  end

  def destroy
    RaNote.find(params[:id]).destroy!
    head :no_content
  end
end
