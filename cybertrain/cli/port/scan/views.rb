require "cybertrain/cli/port/source"
require "cybertrain/cli/port/rules/views"
require "cybertrain/cli/port/scan/names"
require "cybertrain/cli/port/scan/template"
require "cybertrain/cli/port/scan/view_files"
require "cybertrain/cli/port/scan/view_helpers"
require "cybertrain/cli/port/scan/assets"

module Cybertrain
  module CLI
    module Port
      # app/views, app/components, app/helpers, the assets, the import map,
      # package.json and config/locales.
      class ViewScan < Scan
        # bare: names without a receiver (a partial's local, or a method no
        # file defines); readers: names on a value. Whether a template can
        # call them depends on types, which the views do not show.
        def facts = { names_to_check: { bare: @bare, readers: @readers } }

        private

        def scan
          names = Names.new(@source)
          templates = TemplateScan.new(@source, names)
          files = ViewFileScan.new(@source, names)
          [templates, files, ViewHelperScan.new(@source, names), AssetScan.new(@source)].each do |part|
            @findings.concat(part.run)
          end
          @bare = templates.bare
          @readers = templates.readers
        end
      end
    end
  end
end
