module Cybertrain
  module CLI
    module Port
      # What the application may need after the move: the Rails-to-CyberTrain
      # ratios of the two applications measured in both frameworks, never a
      # measurement of this one.
      module Estimate
        # One CPU core, on the date given. `rails` and `cybertrain` in +unit+.
        Measure = Struct.new(:rails, :cybertrain) do
          def ratio = rails / cybertrain
        end
        # docs/benchmark.md, from bench/results/2026-11-24-scaffold.json.
        SCAFFOLD = { memory: Measure.new(176.7, 23.7), start: Measure.new(1.30, 0.0162),
                     size: Measure.new(133.6, 10.6) }.freeze
        # bench/results/2026-11-24.json: examples/blog and the same blog in Rails.
        BLOG = { memory: Measure.new(188.6, 29.6), start: Measure.new(2.06, 0.0405),
                 size: Measure.new(114.0, 11.68) }.freeze
        MEASURED_ON = "2026-11-24"
        LABELS = { memory: "Memory after load (RSS)", start: "Start to first response",
                   size: "What the server needs" }.freeze
        UNITS = { memory: "MB", start: "s", size: "MB" }.freeze
        # Up to this many tables the scaffold alone is the nearest measurement.
        SMALL_TABLES = 3

        def self.small?(tables) = tables.positive? && tables <= SMALL_TABLES

        # [lowest, highest] ratio of the measured applications.
        def self.ratios(key) = [SCAFFOLD[key].ratio, BLOG[key].ratio].minmax

        # [lowest, highest] CyberTrain figure for a Rails figure of the
        # application itself.
        def self.apply(key, rails) = ratios(key).map { |ratio| rails / ratio }.sort

        def self.figure(key, value)
          digits = if key == :start then value < 0.1 ? 3 : 2
                   elsif value < 10 then 1
                   else 0
                   end
          "#{format("%.#{digits}f", value)} #{UNITS[key]}"
        end

        def self.ratio_text(value) = format(value < 20 ? "%.1fx" : "%.0fx", value)
      end
    end
  end
end
