# What gen/app.rb writes for an application without the file, for a test that
# loads a fixture's models one by one. In a file of its own: script/test-bundle
# puts what a test requires above what it declares, so that a class written in
# the test would come after the models that inherit from it.
class ApplicationRecord < Cybertrain::Model
end
