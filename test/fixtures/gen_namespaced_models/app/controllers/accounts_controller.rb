class AccountsController < ApplicationController
  def show
    @account = Account.find(params[:id])
    @imports = @account.imports.order(:id).to_a
  end
end
