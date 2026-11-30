module Cybertrain
  module DB
    module MySQL
      # A bind value sent as bytes (MYSQL_TYPE_BLOB) rather than as text:
      # a NUL byte or a byte above 127 is stored as it is. Every other
      # String binds as text.
      class Blob
        # The bytes to send. The name cybertrain's DB::Blob uses (one
        # method name, one return type: spikes/NOTES.md rules 10 and 34).
        # @return [String]
        attr_reader :blob_bytes

        # @param bytes [String] the raw bytes (any encoding; only the bytes count)
        def initialize(bytes)
          @blob_bytes = bytes
        end
      end
    end
  end
end
