require_relative "../services/cm_counter"

class CmCard < ApplicationRecord
  include CmLimited

  self.cap = 7

  WORDS = %i[first size].freeze

  belongs_to :cm_board, optional: true

  delegate :name, :open_to?, to: :cm_board # every card has one
  delegate(
    :name, # with the board's name before it
    :owner_name, :"owner_name=",
    to: :cm_board, prefix: :board, allow_nil: true
  )
  delegate :to_s, to: :cm_board, prefix: true
  delegate :[], to: :title
  delegate(*WORDS, to: "cm_board.words", prefix: :word)
  delegate :count_up, to: CmCounter
  delegate :cap_text, to: :class

  class_attribute :icons, default: { open: "o" }, instance_writer: false

  def self.cap_text = "at most #{cap}"

  def secret_size = secret.size

  def line_here = __LINE__

  private

  delegate :words, to: :cm_board

  private delegate :name, to: :cm_board, prefix: :secret

  def secret = secret_name
end
