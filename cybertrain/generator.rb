# The generator behind `spin run gen`: an app's bin/gen.rb requires this,
# then the line of each package that extends gen (Gen::Extension), then its
# config/routes.rb, then calls Cybertrain::Gen::Runner.run.
require "cybertrain/generator/runner"

# The files `draw(:admin)` draws, before bin/gen.rb requires them; a compiled
# gen has them built in.
if RUBY_ENGINE == "ruby"
  require "cybertrain/generator/route_files_loader"
  Cybertrain::Gen::RouteFiles.load_as_they_are(".")
end

# bin/gen.rb requires a package's file that is not there: Ruby names the file
# alone, so the package and the command that adds it are printed as gen ends.
# Only in the gen program (bin/gen.rb, or build/bin/gen compiled), and only
# when that LoadError is what ends it.
at_exit do
  error = $!
  if error.is_a?(LoadError) && File.basename($PROGRAM_NAME, ".rb") == "gen"
    unloaded = Cybertrain::Gen::Extensions.unloaded("bin/gen.rb", error.message)
    puts unloaded unless unloaded.empty?
  end
end
