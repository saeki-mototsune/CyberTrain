class ApplicationController < ActionController::Base
  rescue_from ActiveRecord::RecordNotDestroyed do |e|
    render plain: "kept: #{e.record.class.name}", status: :conflict
  end
  rescue_from "ActiveRecord::RecordNotUnique", with: :taken

  private

  def taken
    render plain: "taken", status: :conflict
  end
end
