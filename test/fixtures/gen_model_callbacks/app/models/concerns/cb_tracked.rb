# A concern whose callbacks take the place of the `include` line, among the
# model's own.
module CbTracked
  extend ActiveSupport::Concern

  included do
    before_save :track_first, :track_second, if: :tracked?
    after_save(if: :tracked?) { |record| CB_LOG << "tracked #{record.title}" }
  end

  private

  def track_first = CB_LOG << "track_first"
  def track_second = CB_LOG << "track_second"
  def tracked? = body == "tracked"
end
