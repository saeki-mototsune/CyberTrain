class MemosController < ApplicationController
  def create
    @memo = Memo.new(memo_params)
    @memo.save
    head 201
  end

  def update
    @memo = Memo.find(params[:id])
    @memo.update(memo_params)
    head 200
  end

  private

  def memo_params
    params.require(:memo).permit(:title, :size, :written_at)
  end
end
