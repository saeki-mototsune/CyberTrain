# Cybertrain::PublicFiles -- the application's public/ files held in the
# binary: a table, path below public/ => bytes, that gen/public.rb installs
# when the application loads. Static, ErrorPages and Assets.load_kept ask it
# before the disk. While the table is empty they read the disk alone.
# No requires: Static's program stays small.
module Cybertrain
  # The public/ files embedded in the binary.
  # @api public
  module PublicFiles
    # The public_root the table stands for. It is the application's own
    # public/, so an application that serves another directory reads only
    # that directory.
    ROOT = "public"

    # Typed empty Hash in a module-level ivar (spikes/NOTES.md rules 9, 18).
    # Written while the application loads, before any request; read-only
    # afterwards, so the workers share it without a lock.
    @files = { "" => "" }
    @files.delete("")

    # Installs gen/public.rb's table, in place of any earlier one.
    # @param files [Hash{String => String}] path below public/ (UTF-8, no
    #   leading "/") => the file's bytes
    # @return [nil]
    # @api public
    def self.install(files)
      @files = files
      nil
    end

    # @param root [String] the public_root asked for
    # @param path [String] the path below it
    # @return [Boolean] whether the table holds that file
    # @api public
    def self.embedded?(root, path)
      root == ROOT && @files.key?(path)
    end

    # The file's bytes, as File.read answers them: a String of the
    # caller's own, tagged UTF-8. A response body can be appended to, and
    # one that shared the table's String would change the file for every
    # later request; a binary one could not be joined to other text.
    # @param root [String] the public_root asked for
    # @param path [String] the path below it
    # @return [String] "" for a file the table does not hold
    # @api public
    def self.read(root, path)
      return "" unless embedded?(root, path)

      @files[path].to_s.dup.force_encoding("UTF-8")
    end

    # @return [Integer] how many files the table holds
    # @api public
    def self.size
      @files.size
    end

    # Empties the table (tests); the Hash {.install} was given is left as
    # it is.
    # @return [nil]
    # @api private
    def self.reset!
      files = { "" => "" }
      files.delete("")
      @files = files
      nil
    end
  end
end
