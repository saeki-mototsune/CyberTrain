# The directory of spinel-http, cybertrain's HTTP layer (docs/design.md
# D91), for the scripts that read or load its source under CRuby: the
# checkout spin.lock pins, found as script/spin_package_path.rb finds a
# package.
#
# usage: require_relative "spinel_http_path"; SpinelHttpPath.root
#        ruby script/spinel_http_path.rb      prints the directory
require_relative "spin_package_path"

module SpinelHttpPath
  ROOT = SpinPackagePath::ROOT

  # @return [String]
  def self.root
    SpinPackagePath.root("spinel-http")
  end

  # The `-I` directories in `spin flags` output (SpinPackagePath.include_dirs).
  def self.include_dirs(out)
    SpinPackagePath.include_dirs(out)
  end
end

puts SpinelHttpPath.root if $PROGRAM_NAME == __FILE__
