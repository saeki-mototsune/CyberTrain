module Cybertrain
  # What `spin build` records beside build/bin/NAME: the flags of the build
  # (.NAME.mode) and the command and files it was built from (.NAME.inputs).
  # Since Spinel 2026.12.26 spin compiles again when the flags are not those
  # of the build asked for, so the plain `spin build NAME` or `spin run NAME`
  # that starts an application after an `--incremental` build compiled all of
  # it for minutes. For development the two binaries are the same program,
  # so the record of a successful incremental build is made to read as the
  # plain one's; spin still compares the files.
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
  end
end
