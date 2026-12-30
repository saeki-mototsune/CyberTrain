class Page
  belongs_to :author, optional: true
  has_many :sections
  has_one :lead, class_name: "Section", dependent: :destroy
  accepts_nested_attributes_for :lead

  def title = super.to_s == "" ? "none" : super

  def title=(value)
    super(value.to_s.strip)
  end

  def author=(author)
    super
    self.byline = author.nil? ? "" : "by #{author.name}"
  end

  def author = super || Author.new(name: "nobody")

  def sections = super.order(:body)

  def sections=(list)
    SAVES << "sections="
    super
  end

  def build_heading(text) = sections.build(body: text)
end
