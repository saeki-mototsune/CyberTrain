# Its associations name classes of its own (Account::Import) before those
# beside it, as Rails finds them.
class Account < ApplicationRecord
  has_many :imports, dependent: :destroy
  has_many :exports
  has_many :shared_exports, class_name: "::Export"
  has_many :sources, class_name: "Feeds::Source"
  has_many :subscriptions, class_name: "Push::Subscription", dependent: :delete_all
  has_many :import_notes, through: :imports, source: :notes

  validates :name, presence: true

  def latest_import = Import.order(id: :desc).first
end
