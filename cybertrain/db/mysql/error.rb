# The errors the MySQL driver raises (docs/design.md D100: the driver
# depends on nothing else in cybertrain). Every failure of a session, a
# packet or the server is an Error; the classes below narrow it.
#
# A message is the server's own text with "(MySQL CODE, SQLSTATE)" for a
# server error, or names the server by host:port, never its password.
module Cybertrain
  module DB
    module MySQL
      # The base of everything the driver raises.
      class Error < StandardError
      end

      # A unique or primary key constraint refused a statement (1062).
      class UniqueViolation < Error
      end

      # A foreign key constraint refused a statement (1216, 1217, 1451, 1452).
      class ForeignKeyViolation < Error
      end

      # The server rolled the transaction back to break a lock cycle (1213).
      class Deadlock < Error
      end

      # A statement gave up waiting for a lock (1205).
      class LockTimeout < Error
      end

      # The session is gone: the server could not be reached, ended the
      # session, or the stream went out of step.
      class ConnectionLost < Error
      end
    end
  end
end
