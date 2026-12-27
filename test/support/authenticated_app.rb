require "cybertrain/cli/authentication"
require "cybertrain/cli/source_edit"
require_relative "file_tree"

# Shared by the framework tests that need an application with authentication
# (`require_relative "support/authenticated_app"`), as `cybertrain generate
# authentication` leaves it: test/fixtures/authenticated_app, whose SOURCE
# says what is in it. Not a test program itself.
module AuthenticatedApp
  # Read while the program loads, before a test leaves the repository's root.
  FIXTURE = "#{Dir.pwd}/test/fixtures/authenticated_app"

  # Copies the fixture's files into the application at root and puts `include
  # Authentication` into its ApplicationController, once.
  # @param confirmable [Boolean] as `--confirmable` writes them
  # @return [nil]
  def self.add(root, confirmable)
    FileTree.copy(AuthenticatedApp.source(confirmable), root)
    path = "#{root}/app/controllers/application_controller.rb"
    text = File.read(path)
    return nil if Cybertrain::CLI::Authentication.included?(text)

    line = "  #{Cybertrain::CLI::Authentication::INCLUDE_LINE}\n"
    File.write(path, Cybertrain::CLI::SourceEdit.insert_after_line(text, "class ApplicationController < Cybertrain::Controller", line))
    nil
  end

  # The directory of the fixture's files.
  def self.source(confirmable)
    "#{FIXTURE}/#{confirmable ? "confirmable" : "plain"}"
  end
end
