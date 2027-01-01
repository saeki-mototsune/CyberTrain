class PlainJob < ApplicationJob
  def perform(text)
    LOG << "plain #{text}"
    raise "no policy takes this" if text == "fail"
  end
end
