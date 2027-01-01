class VrFolio < VrSheet
  attr_accessor :pages

  def title = "Folio #{super}"

  private

  def bound = "bound"
  def described = "folio"
end
