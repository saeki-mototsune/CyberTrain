# The directory of spinel-mysql, the MySQL driver cybertrain's MySQL
# adapter is built on (docs/design.md D100), for the scripts that load its
# source under CRuby: the checkout spin.lock pins, found as
# script/spin_package_path.rb finds a package.
#
# usage: require_relative "spinel_mysql_path"; SpinelMysqlPath.root
#        ruby script/spinel_mysql_path.rb      prints the directory
require_relative "spin_package_path"

module SpinelMysqlPath
  # @return [String]
  def self.root
    SpinPackagePath.root("spinel-mysql")
  end
end

puts SpinelMysqlPath.root if $PROGRAM_NAME == __FILE__
