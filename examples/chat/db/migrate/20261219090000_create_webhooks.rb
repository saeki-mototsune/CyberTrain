class CreateWebhooks < Cybertrain::Migration::Base
  def change
    # A bot's webhook, as the original's: the URL a message for the bot
    # (a mention of it, or any message in a direct room it is in) is
    # POSTed to as JSON (Webhook#deliver).
    create_table "webhooks" do |t|
      t.references :user, on_delete: :cascade
      t.string "url", null: false
      t.timestamps
    end
  end
end
