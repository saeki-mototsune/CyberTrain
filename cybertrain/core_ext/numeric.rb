# Numbers of bytes: `5.megabytes # => 5242880`, `1.5.kilobytes # => 1536.0`.
class Integer
  # @return [Integer] the number itself
  # @api public
  def bytes = self

  # @return [Integer] the number itself
  # @api public
  def byte = self

  # @return [Integer] `1.kilobytes` is 1_024
  # @api public
  def kilobytes = self * 1_024

  # @return [Integer] {#kilobytes}
  # @api public
  def kilobyte = self * 1_024

  # @return [Integer] `1.megabytes` is 1_048_576
  # @api public
  def megabytes = self * 1_048_576

  # @return [Integer] {#megabytes}
  # @api public
  def megabyte = self * 1_048_576

  # @return [Integer] `1.gigabytes` is 1_073_741_824
  # @api public
  def gigabytes = self * 1_073_741_824

  # @return [Integer] {#gigabytes}
  # @api public
  def gigabyte = self * 1_073_741_824

  # @return [Integer] `1.terabytes` is 1_099_511_627_776
  # @api public
  def terabytes = self * 1_099_511_627_776

  # @return [Integer] {#terabytes}
  # @api public
  def terabyte = self * 1_099_511_627_776

  # @return [Integer] `1.petabytes` is 1_125_899_906_842_624
  # @api public
  def petabytes = self * 1_125_899_906_842_624

  # @return [Integer] {#petabytes}
  # @api public
  def petabyte = self * 1_125_899_906_842_624
end

class Float
  # @return [Float] the number itself
  # @api public
  def bytes = self

  # @return [Float] the number itself
  # @api public
  def byte = self

  # @return [Float] `1.kilobytes` is 1_024
  # @api public
  def kilobytes = self * 1_024

  # @return [Float] {#kilobytes}
  # @api public
  def kilobyte = self * 1_024

  # @return [Float] `1.megabytes` is 1_048_576
  # @api public
  def megabytes = self * 1_048_576

  # @return [Float] {#megabytes}
  # @api public
  def megabyte = self * 1_048_576

  # @return [Float] `1.gigabytes` is 1_073_741_824
  # @api public
  def gigabytes = self * 1_073_741_824

  # @return [Float] {#gigabytes}
  # @api public
  def gigabyte = self * 1_073_741_824

  # @return [Float] `1.terabytes` is 1_099_511_627_776
  # @api public
  def terabytes = self * 1_099_511_627_776

  # @return [Float] {#terabytes}
  # @api public
  def terabyte = self * 1_099_511_627_776

  # @return [Float] `1.petabytes` is 1_125_899_906_842_624
  # @api public
  def petabytes = self * 1_125_899_906_842_624

  # @return [Float] {#petabytes}
  # @api public
  def petabyte = self * 1_125_899_906_842_624
end
