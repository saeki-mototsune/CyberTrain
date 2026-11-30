require 'spec_helper'

RSpec.describe 'Line lengths' do
  it 'does not exceed 120 characters in source files' do
    Dir.glob('**/*.rb').each do |file|
      File.readlines(file).each_with_index do |line, idx|
        expect(line.chomp.length).to be <= 120, "#{file}:#{idx+1} is #{line.chomp.length} chars"
      end
    end
  end
end
