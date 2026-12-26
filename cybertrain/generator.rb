# The generator behind `spin run gen`: an app's bin/gen.rb requires this,
# then the line of each package that extends gen (Gen::Extension), then its
# config/routes.rb, then calls Cybertrain::Gen::Runner.run.
require "cybertrain/generator/runner"

# bin/gen.rb requires a package's file that is not there: Ruby names the file
# alone, so the package and the command that adds it are printed as gen ends.
# Only in the gen program (bin/gen.rb, or build/bin/gen compiled), and only
# when it ended before Runner.run.
at_exit do
  if File.basename($PROGRAM_NAME, ".rb") == "gen" && !Cybertrain::Gen::Runner.gen_reached?
    unloaded = Cybertrain::Gen::Extensions.unloaded("bin/gen.rb")
    puts unloaded unless unloaded.empty?
  end
end
