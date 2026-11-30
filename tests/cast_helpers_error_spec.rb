require 'spec_helper'

RSpec.describe CyberTrain::Cast do
  it 'returns nil for invalid integer' do
    expect(CyberTrain::Cast.int('abc')).to be_nil
  end

  it 'returns empty string for non-string input to str' do
    expect(CyberTrain::Cast.str(123)).to eq('')
  end

  it 'handles binary nil input without raising' do
    expect { CyberTrain::Cast.binary(nil) }.not_to raise_error
  end

  it 'returns default for float with invalid value' do
    expect(CyberTrain::Cast.float('xyz')).to eq(0.0)
  end
end
