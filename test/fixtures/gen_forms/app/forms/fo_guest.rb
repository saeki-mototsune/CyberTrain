# What a class may hide of the one above it, and show.
class FoGuest < FoStaff
  attribute :age, :integer, default: 4
  attribute :expires, :date

  private :admin=, :list
  private :note
  public :badge, :badge=
  undef_method :rank=

  private

  def role=(value)
    @role = value
  end
end
