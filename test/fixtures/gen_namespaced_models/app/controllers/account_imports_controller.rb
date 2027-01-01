class AccountImportsController < ApplicationController
  skip_forgery_protection

  def new
    @import = Account::Import.new
  end

  def show
    render plain: Account::Import.find(params[:id]).summary
  end

  def create
    import = Account::Import.new(params.require(:account_import).permit(:account_id, :label))
    import.save!
    redirect_to import
  end
end
