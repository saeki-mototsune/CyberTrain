require "cybertrain/test"
require "cybertrain/model"
require "cybertrain/generator/model_lift"
require "cybertrain/validator"

# ModelLift::RECORD_METHODS is written out, since gen compiled asks no class
# for its methods: here it is compared with what a record has.

RECORD_METHODS = Cybertrain::Gen::ModelLift::RECORD_METHODS

test "each name of RECORD_METHODS is a method of a record" do
  assert_equal [], RECORD_METHODS.reject { |name| Cybertrain::Model.method_defined?(name) || name == "changes" }
end

test "each method that Cybertrain::Model documents for an application is in RECORD_METHODS" do
  documented = []
  ["cybertrain/validated.rb", "cybertrain/validated/callbacks.rb", "cybertrain/model.rb",
   *Dir["cybertrain/model/*.rb"]].each do |file|
    doc = false
    File.foreach(file) do |line|
      doc = true if line.include?("# @api public")
      found = line.match(/\A    def ([a-z_]+[?!]?)/)
      documented << found[1] if found && doc && !%w[initialize self].include?(found[1])
      doc = false unless line.strip.start_with?("#")
    end
  end
  assert_equal [], documented - RECORD_METHODS
end

test "RuleScan reads the options that Validator asks a record for" do
  asked = Cybertrain::Validator::ASKED_OPTIONS.to_h { |rule, options| [rule.to_s, options.map(&:to_s).sort] }
  asked["comparison"] = Cybertrain::Validator::COMPARISONS.map(&:to_s).sort
  assert_equal asked, Cybertrain::Gen::RuleScan::ASKED.transform_values(&:sort)
end

Cybertrain::Test.run!
