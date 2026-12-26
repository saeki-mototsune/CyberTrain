module Cybertrain
  # What `spin build` records beside build/bin/NAME: the flags of the build
  # (.NAME.mode) and the command and files it was built from (.NAME.inputs).
  # Since Spinel 2026.12.26 spin compiles again when the flags are not those
  # of the build asked for, so the plain `spin build NAME` or `spin run NAME`
  # that starts an application after an `--incremental` build compiled all of
  # it for minutes. For development the two binaries are the same program,
  # so the record of a successful incremental build is made to read as the
  # plain one's; spin still compares the files.
  #
  # The record also names every file by its absolute path, so an application
  # moved or copied with its times (`mv`, `cp -a`) compiled again at its next
  # start. Its record is made to name the new directory; spin then compares
  # it with what a build would read there, and compiles on any difference.
  module SpinStamp
    INCREMENTAL = "release --incremental"
    PLAIN = "release"

    # Call after `spin build NAME -- --incremental` succeeded in root. Does
    # nothing after another build, or where spin keeps no such record.
    # @return [nil]
    def self.accept_incremental(root, name)
      bin = File.join(File.expand_path(root), "build", "bin")
      mode = File.join(bin, ".#{name}.mode")
      return nil unless File.exist?(mode) && File.read(mode).strip == INCREMENTAL

      inputs = File.join(bin, ".#{name}.inputs")
      if File.exist?(inputs)
        text = File.read(inputs)
        File.write(inputs, text.sub(" --incremental -o ", " -o "))
      end
      File.write(mode, PLAIN)
      nil
    rescue SystemCallError
      nil
    end

    # Call before a plain `spin build NAME` or `spin run NAME` in root. Does
    # nothing where the binary was built in root, or without a record.
    # @return [nil]
    def self.accept_moved(root, name)
      inputs = File.join(File.expand_path(root), "build", "bin", ".#{name}.inputs")
      return nil unless File.exist?(inputs)

      here = File.realpath(root)
      text = File.read(inputs)
      built = built_in(text, name)
      return nil if built == "" || built == here

      File.write(inputs, text.gsub(" #{built}/", " #{here}/").gsub(" #{built} ", " #{here} "))
      nil
    rescue SystemCallError
      nil
    end

    # The directory whose build/bin/NAME the recorded command (the first
    # line) writes; "" when it names none.
    def self.built_in(text, name)
      command = text.split("\n").first.to_s
      from = command.rindex(" -o ")
      return "" if from.nil?

      out = command[(from + 4)..].to_s.split(" ").first.to_s
      tail = "/build/bin/#{name}"
      out.start_with?("/") && out.end_with?(tail) ? out[0, out.size - tail.size].to_s : ""
    end
  end
end
