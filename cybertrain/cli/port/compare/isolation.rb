require "cybertrain/config"

# Loaded into the application that `cybertrain port --compare` runs, before
# its config/app.rb: a recorded request that uploads, deletes or mails must not
# reach the files, the bucket or the mail server the application is set up
# with. What config/app.rb assigns to these is not taken.
files = ENV.fetch("CYBERTRAIN_REPLAY_FILES")
Cybertrain.config.upload_root = File.join(files, "uploads")
Cybertrain.config.storage_root = File.join(files, "storage")
Cybertrain.config.mail_delivery_method = :test

module Cybertrain
  # Config's setters without effect.
  # @api private
  module ReplaySettings
    def upload_root=(value); end
    def storage_root=(value); end
    def mail_delivery_method=(value); end
  end

  Config.prepend(ReplaySettings)

  # Storage.service= is there once the application loads cybertrain/storage.
  module Storage
    def self.singleton_method_added(name)
      return unless name == :service= && !@replayed

      @replayed = true
      define_singleton_method(:service=) { |_service| nil }
    end
  end
end
