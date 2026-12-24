# What `cybertrain build --static` (or `--target=`) links into the binary beside the
# application: nothing here, since an ordinary build finds its libraries on
# the machine. A static build puts a file of the same name first on the load
# path (CLI::StaticBuild.parts_source), so this one is only ever required as
# "cybertrain/static_parts", never with require_relative.
module Cybertrain
  # @api private
  module StaticParts
    # Whether the binary is static.
    LINKED = false

    # Whether it can open a shared library (dlopen): a static one for Linux
    # cannot, one for macOS can.
    OPENS_LIBRARIES = true

    # The application's name in a desktop build (`cybertrain build
    # --desktop`, Cybertrain::Desktop), "" in any other.
    DESKTOP = ""

    # The system a static binary is for, "macos" or "linux".
    SYSTEM = ""

    # The licenses of the libraries in it, as {Licenses.section} writes them.
    NOTICES = ""
  end
end
