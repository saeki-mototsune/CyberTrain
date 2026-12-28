# A bot's webhook, as the original's Webhook: the URL a message for the
# bot is POSTed to as JSON (User#deliver_webhook_later queues
# BotWebhookJob, which calls deliver). Columns (url), `user` come from
# gen/models/webhook.rb.
#
# What the bot answers is posted to the room as the bot: a 200 with a
# text/plain or text/html body in UTF-8 becomes a message, as text (an
# empty or blank body posts nothing, as a bot that answers later through the bot API
# does). Any other answer posts nothing; a bot that cannot be reached
# or does not answer in time gets a message saying so.
class Webhook < ApplicationRecord
  # Seconds for connecting and for each read, as the original's.
  ENDPOINT_TIMEOUT = 7

  belongs_to :user

  validates :url, presence: true, length: { maximum: 2048 }
  validate :http_url

  # Sends the message to the bot and posts its reply. Private addresses
  # are allowed, as the original's: only an administrator sets the URL,
  # and bots often live on the operator's own network.
  def deliver(message)
    client = Cybertrain::HttpClient.new(timeout: ENDPOINT_TIMEOUT, deadline: ENDPOINT_TIMEOUT * 2,
                                        allow_private: true)
    response = client.post(url.to_s, payload(message), content_type: "application/json")
    text = reply_text(response)
    reply_to(message.room, text) unless text.empty?
    nil
  rescue Cybertrain::HttpClient::TimeoutError
    reply_to(message.room, "Failed to respond within #{ENDPOINT_TIMEOUT} seconds")
    nil
  rescue Cybertrain::HttpClient::Error => e
    Cybertrain.logger.warn("Failed to reach the webhook of bot #{user_id}: #{e.message}")
    reply_to(message.room, "Failed to respond")
    nil
  end

  # The JSON the bot receives, as the original's: who wrote, where
  # (room.path is where the bot answers through the bot API) and what.
  def payload(message)
    author = message.user
    room = message.room
    JSON.generate({
                    "user" => { "id" => author.id, "name" => author.name.to_s },
                    "room" => { "id" => room.id, "name" => room.name.to_s,
                                "path" => "/rooms/#{room.id}/#{user.bot_key}/messages" },
                    "message" => { "id" => message.id,
                                   "body" => { "html" => MessageFormat.html(message.body.to_s, Message.member_names(room.id)),
                                               "plain" => without_recipient_mentions(message.body.to_s) },
                                   "path" => "/rooms/#{room.id}/messages/#{message.id}" }
                  })
  end

  # The text a reply posts: the body of a 200 that is text/plain or
  # text/html, "" for anything else.
  def reply_text(response)
    return "" unless response.status == 200

    type = response.header("Content-Type").to_s.split(";")[0].to_s.strip.downcase
    return "" unless type == "text/plain" || type == "text/html"

    text = response.body.to_s.dup.force_encoding("UTF-8")
    text.valid_encoding? ? text.strip : ""
  end

  # The message text without the @mention of this webhook's bot, and
  # without the spaces around it.
  def without_recipient_mentions(text)
    name = user.name.to_s
    return text.strip if name.empty?

    mention = "@#{name}".downcase
    out = +""
    s = text
    lower = s.downcase
    i = 0
    while i < s.bytesize
      at = lower.byteindex(mention, i)
      if at.nil?
        out << s.byteslice(i, s.bytesize - i).to_s
        break
      end
      out << s.byteslice(i, at - i).to_s
      i = at + mention.bytesize
    end
    out.strip
  end

  def http_url
    text = url.to_s
    return nil if text.empty? || Webhook.url?(text)

    errors.add(:url, I18n.error_message("webhook", :url, :invalid))
    nil
  end

  # Whether text is a URL a webhook takes: http or https, with a host,
  # within 2048 bytes (User.create_bot and User#update_bot check it
  # before the bot is saved).
  def self.url?(text)
    s = text.to_s
    return false if s.bytesize > 2048 || s.bytes.any? { |b| b <= 32 || b == 127 }

    rest = if s.start_with?("http://")
             s.byteslice(7, s.bytesize - 7).to_s
           elsif s.start_with?("https://")
             s.byteslice(8, s.bytesize - 8).to_s
           else
             ""
           end
    !rest.empty? && !rest.start_with?("/")
  end

  private

  def reply_to(room, text)
    reply = Message.new(room_id: room.id, user_id: user_id, body: text)
    RoomActivity.posted(reply) if reply.save
    nil
  end
end
