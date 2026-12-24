# What `cybertrain build --static` links into the binary beside the
# application: nothing here, since an ordinary build finds its libraries on
# the machine. A static build puts a file of the same name first on the load
# path (CLI::StaticBuild.parts_source), so this one is only ever required as
# "cybertrain/static_parts", never with require_relative.
module Cybertrain
  # @api private
  module StaticParts
    # Whether the binary is static.
    LINKED = false

    # The licenses of the libraries in it, as {Licenses.section} writes them.
    NOTICES = ""
  end
end
