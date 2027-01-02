require "cybertrain/test"
require "cybertrain/active_record"
require "cybertrain/controller"
require "cybertrain/http/query"
require "cybertrain/rails_names"
require "cybertrain/session"
require "cybertrain/form_object"

# The form objects of docs/design.md D274, on the checked-in gen/ files of
# test/fixtures/gen_forms: `include ActiveModel::Model` and the modules
# beside it on a plain class. The answers are those of ActiveModel 8.0.2 on
# the same files under app/. test/gen_forms.rb checks that gen writes these files.
require_relative "fixtures/gen_forms/gen/forms/fo_form/import"
require_relative "fixtures/gen_forms/gen/forms/fo_rules"
require_relative "fixtures/gen_forms/gen/forms/fo_types"
require_relative "fixtures/gen_forms/gen/forms/fo_bare"
require_relative "fixtures/gen_forms/gen/forms/fo_checkout"
require_relative "fixtures/gen_forms/gen/forms/fo_late"
require_relative "fixtures/gen_forms/gen/forms/fo_listed"
require_relative "fixtures/gen_forms/gen/forms/fo_member"
require_relative "fixtures/gen_forms/gen/forms/fo_plain"
require_relative "fixtures/gen_forms/gen/forms/fo_form/sub_import"
require_relative "fixtures/gen_forms/gen/forms/fo_order"
require_relative "fixtures/gen_forms/gen/forms/fo_staff"
require_relative "fixtures/gen_forms/gen/forms/fo_guest"
require_relative "fixtures/gen_forms/gen/forms/fo_lodger"
require_relative "fixtures/gen_forms/app/validators/fo_odd_validator"
require_relative "fixtures/gen_forms/app/validators/fo_pair_validator"
require_relative "fixtures/gen_forms/gen/concerns/models/concerns/fo_named"
require_relative "fixtures/gen_forms/gen/concerns/forms/concerns/fo_phoned"
require_relative "fixtures/gen_forms/app/models/fo_form/import"
require_relative "fixtures/gen_forms/gen/lifted/models/fo_rules"
require_relative "fixtures/gen_forms/app/models/fo_types"
require_relative "fixtures/gen_forms/app/forms/fo_bare"
require_relative "fixtures/gen_forms/gen/lifted/forms/fo_checkout"
require_relative "fixtures/gen_forms/app/forms/fo_late"
require_relative "fixtures/gen_forms/gen/lifted/forms/fo_listed"
require_relative "fixtures/gen_forms/app/forms/fo_member"
require_relative "fixtures/gen_forms/app/forms/fo_plain"
require_relative "fixtures/gen_forms/app/models/fo_form/sub_import"
require_relative "fixtures/gen_forms/app/forms/fo_order"
require_relative "fixtures/gen_forms/app/forms/fo_staff"
require_relative "fixtures/gen_forms/app/forms/fo_guest"
require_relative "fixtures/gen_forms/app/forms/fo_lodger"
require_relative "fixtures/gen_forms/gen/concerns"

def messages(form, context = nil)
  form.valid?(context)
  form.errors.full_messages
end

# The body of a request, as a controller has it.
def sent(query) = Cybertrain::Query.parse(query)

def view(src, form)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/forms/new", { "host" => "example.test" }, ""))
  ctx.session = Cybertrain::Session.new({ "_csrf_token" => "T0K" })
  env = {}
  env["form"] = form
  template = Cybertrain::Template::Template.parse(src, "forms/new")
  Cybertrain::Template::Interpreter.new(Cybertrain::Template::Helpers.new(Cybertrain::Controller.new(ctx))).render(template, env)
end

# A dictionary, as gen/locales.rb installs one.
module FormTexts
  TEXTS = {
    "en.activemodel.attributes.fo_form/import.kind" => "Sort",
    "en.activemodel.errors.models.fo_form/import.attributes.kind.inclusion" => "is no sort",
    "en.activemodel.errors.models.fo_form/sub_import.attributes.kind.inclusion" => "is no sort of ours",
    "en.activemodel.attributes.fo_bare.x" => "Ex",
    "en.activerecord.attributes.fo_plain.x" => "of a table"
  }.freeze

  def self.lookup(key) = TEXTS[key]
  def self.lookup_list(key) = key == "\u0000" ? [""] : []
  def self.resolver = ->(key) { FormTexts.lookup(key) }
  def self.list_resolver = ->(key) { FormTexts.lookup_list(key) }
  def self.none = ->(key) { key == "\u0000" ? "" : nil }
end

test "new gives each value to its writer" do
  assert_equal 1, FoForm::Import.new(data: 1, "kind" => "z").data
  assert_equal "z", FoForm::Import.new(data: 1, "kind" => "z").kind
  assert_nil FoForm::Import.new.data
  assert_nil FoForm::Import.new(nil).data
  assert_nil FoForm::Import.new({}).data
end

test "a name without a public writer is refused" do
  e = assert_raises(ActiveModel::UnknownAttributeError) { FoForm::Import.new(zip: 1) }
  assert_equal "unknown attribute 'zip' for FoForm::Import.", e
  assert_equal "unknown attribute 'read_only' for FoForm::Import.",
               assert_raises(ActiveModel::UnknownAttributeError) { FoForm::Import.new(read_only: 1) }
  assert_equal "unknown attribute 'secret' for FoForm::Import.",
               assert_raises(ActiveModel::UnknownAttributeError) { FoForm::Import.new(secret: 1) }
  assert_equal "unknown attribute 'zip' for FoForm::SubImport.",
               assert_raises(ActiveModel::UnknownAttributeError) { FoForm::SubImport.new(zip: 1) }
  assert_includes assert_raises(ArgumentError) { FoForm::Import.new([1]) }, "Array passed"
end

test "parameters have to be permitted" do
  params = sent("fo_form_import[data]=1&fo_form_import[kind]=a&fo_form_import[secret]=2")
  assert_raises(ActiveModel::ForbiddenAttributesError) { FoForm::Import.new(params[:fo_form_import]) }
  assert_raises(ActiveModel::ForbiddenAttributesError) do
    FoForm::Import.new.assign_attributes(params.require(:fo_form_import))
  end
  form = FoForm::Import.new(params.expect(fo_form_import: [:data, :kind]))
  assert_equal "1", form.data
  assert_equal "a", form.kind
  # What is permitted and has no public writer is refused all the same.
  assert_raises(ActiveModel::UnknownAttributeError) do
    FoForm::Import.new(params.expect(fo_form_import: [:data, :secret]))
  end
end

test "assign_attributes and attributes=" do
  form = FoForm::Import.new
  form.assign_attributes(data: 2)
  form.attributes = { kind: "b" }
  assert_equal 2, form.data
  assert_equal "b", form.kind
end

test "valid?, invalid?, validate and errors" do
  form = FoForm::Import.new
  assert !form.valid?
  assert form.invalid?
  assert !form.validate
  assert_equal ["Data can't be blank"], form.errors.full_messages
  assert_equal ["can't be blank"], form.errors[:data]
  form.data = 1
  assert form.valid?
  assert form.errors.empty?
end

test "a rule with on: runs in its context alone" do
  form = FoForm::Import.new(data: 1, kind: "z")
  assert_equal ["Kind is not included in the list"], messages(form, :special)
  assert_equal [], messages(form)
  assert !FoMember.new.valid?(:named)
  assert_nil FoMember.new.validation_context
end

test "validate! raises ActiveModel::ValidationError with the form" do
  begin
    FoForm::Import.new.validate!
    raise "nothing raised"
  rescue ActiveModel::ValidationError => e
    assert_equal "Validation failed: Data can't be blank", e.message
    assert_equal ["Data can't be blank"], e.model.errors.full_messages
  end
  assert_equal true, FoForm::Import.new(data: 1).validate!
  assert_equal "Validation failed: Kind is not included in the list",
               assert_raises(ActiveModel::ValidationError) { FoForm::Import.new(data: 1, kind: "z").validate!(:special) }
end

test "raise ActiveRecord::RecordInvalid takes a form" do
  form = FoForm::Import.new
  form.valid?
  begin
    raise ActiveRecord::RecordInvalid, form
  rescue ActiveRecord::RecordInvalid => e
    assert_equal "Validation failed: Data can't be blank", e.message
    assert_equal ["Data can't be blank"], e.record.errors.full_messages
  end
end

test "a form is not saved: persisted?, to_key and to_param" do
  form = FoForm::Import.new
  assert_equal false, form.persisted?
  assert_nil form.to_key
  assert_nil form.to_param
  member = FoMember.new(id: 3)
  assert_equal [3], member.to_key
  assert_nil member.to_param
  member.saved = true
  assert member.persisted?
  assert_equal "3", member.to_param
end

test "a subclass has the attributes and the rules above it" do
  assert_equal ["Data can't be blank", "More is too short (minimum is 3 characters)"],
               messages(FoForm::SubImport.new(more: "ab"))
  assert_equal ["is invalid"], messages(FoForm::SubImport.new(more: "abc", data: "abc"))
  form = FoForm::SubImport.new(more: "abc", data: "x")
  assert_equal [], messages(form)
  assert_equal "abc/x", form.summary
  assert_equal "FoForm::SubImport", form.model_name
end

test "the attributes, their names and their defaults" do
  assert_equal %w[s i b f d on at raw list size], FoTypes.attribute_names
  attrs = FoTypes.new.attributes
  assert_equal %w[s i b f d on at raw list size], attrs.keys
  assert_equal 3, attrs["i"]
  assert_equal 7, attrs["size"]
  assert_nil attrs["s"]
  one = FoTypes.new
  one.list << 2
  assert_equal [1, 2], one.list
  assert_equal [1], FoTypes.new.list
end

test "the casts are Rails'" do
  form = FoTypes.new(s: true, i: "12abc", b: "foo", f: "1.5x", d: "1.25", on: "2026-01-02", at: "2026-01-02 03:04", raw: "x")
  assert_equal "t", form.s
  assert_equal 12, form.i
  assert_equal true, form.b
  assert_equal 1.5, form.f
  assert_equal 1.25, form.d
  assert_equal "2026-01-02", form.on.to_s
  assert_equal 1767323040, form.at.to_i
  assert_equal "x", form.raw
  assert_equal [0, 1, 1, nil, -3, 4], ["x", 1.9, true, nil, "-3", " 4 "].map { |v| FoTypes.new(i: v).i }
  assert_equal [true, false, true, false, true, false, true, true],
               ["yes", "off", "no", 0, 2, "F", "0.0", "1"].map { |v| FoTypes.new(b: v).b }
  assert_equal ["1", "1.5", "t", "f", "a", nil], [1, 1.5, true, false, :a, nil].map { |v| FoTypes.new(s: v).s }
  blank = FoTypes.new(s: "", i: "", b: "", f: "", d: "", on: "", at: "zzz")
  assert_equal "", blank.s
  assert_nil blank.i
  assert_nil blank.b
  assert_nil blank.f
  assert_nil blank.d
  assert_nil blank.on
  assert_nil blank.at
end

test "the rules of the models, on names without a column" do
  assert_equal [], messages(FoRules.new)
  assert_equal ["Name is too short (minimum is 2 characters)"], messages(FoRules.new(name: "a"))
  assert_equal ["Name is too long (maximum is 5 characters)"], messages(FoRules.new(name: "abcdef"))
  assert_equal ["Code is the wrong length (should be 3 characters)"], messages(FoRules.new(code: "11"))
  assert_equal ["Password confirmation doesn't match Password"],
               messages(FoRules.new(password: "x", password_confirmation: "y"))
  assert_equal [], messages(FoRules.new(password: "x"))
  assert_equal ["Terms must be accepted"], messages(FoRules.new(terms: "0"))
  assert_equal [], messages(FoRules.new(terms: "1"))
  assert_equal ["Age must be greater than 17"], messages(FoRules.new(age: "12"))
  assert_equal ["Age is not a number"], messages(FoRules.new(age: "x"))
  assert_equal [], messages(FoRules.new(age: 20))
end

test "a rule reads a method: a private option, a public value" do
  assert_equal ["Plan is not included in the list"], messages(FoRules.new(plan: "gold"))
  assert_equal [], messages(FoRules.new(plan: "free"))
  assert_equal ["Label is reserved"], messages(FoRules.new(name: "worst"))
end

test "blocks: a message, a condition, validate, validates_each" do
  assert_equal ["Email b of bob is no address"], messages(FoRules.new(email: "b", name: "bob"))
  assert_equal ["never"], messages(FoRules.new(name: "never"))
  assert_equal ["Old code is old"], messages(FoRules.new(old_code: "old"))
end

test "custom validators, and with_options" do
  assert_equal ["Code is 111"], messages(FoRules.new(code: "111"))
  assert_equal ["Name is too short (minimum is 2 characters)", "Email b of a is no address", "a pair"],
               messages(FoRules.new(name: "a", email: "b"))
  assert_equal ["From can't be blank"], messages(FoRules.new, :go)
  assert_equal ["To must be greater than 2"], messages(FoRules.new(from: 2, to: 1), :go)
  assert_equal [], messages(FoRules.new(from: 2, to: 3), :go)
end

test "callbacks run around the rules, and throw :abort stops them" do
  form = FoCheckout.new(card: " a ")
  assert_equal " A ", form.card
  assert_equal 1, form.tries
  assert form.valid?
  assert_equal "A", form.card
  assert_equal ["new", "block", "after 0"], form.log
  bad = FoCheckout.new
  assert !bad.valid?
  assert_equal ["new", "block", "after 1"], bad.log
  stopped = FoCheckout.new(card: "x")
  assert !stopped.valid?(:stopped)
  assert stopped.errors.empty?
  assert_equal ["new", "block"], stopped.log
end

test "names from a constant, and an initialize of the class" do
  form = FoListed.new(title: "t", open: 4)
  assert_equal "t", form.title
  assert_equal 4, form.open
  assert_equal ["Body can't be blank"], messages(form)
  assert_equal "unknown attribute 'zip' for FoListed.",
               assert_raises(ActiveModel::UnknownAttributeError) { FoListed.new(zip: 1) }
end

test "a splat in an option is no list of names" do
  assert_equal [], messages(FoListed.new(title: "t", body: "b", kind: "a"))
  assert_equal ["Kind is none of *KINDS"], messages(FoListed.new(title: "t", body: "b", kind: "z"))
end

# "" for a value that is taken.
def refused_name(form, name)
  form.assign_attributes(name => "1")
  ""
rescue ActiveModel::UnknownAttributeError => e
  e.message
end

test "a writer that a class below makes private takes no value" do
  %i[role admin rank note age phone].each { |name| assert_equal "", refused_name(FoStaff.new, name) }
  assert_equal "unknown attribute 'badge' for FoStaff.", refused_name(FoStaff.new, :badge)
  # `private :admin=`, a definition below `private`, `undef_method`.
  %i[admin role rank].each do |name|
    assert_equal "unknown attribute '#{name}' for FoGuest.", refused_name(FoGuest.new, name)
  end
  %i[note age phone badge].each { |name| assert_equal "", refused_name(FoGuest.new, name) }
  # The class below has them so too, but for what it shows again.
  %i[admin rank inner].each do |name|
    assert_equal "unknown attribute '#{name}' for FoLodger.", refused_name(FoLodger.new, name)
  end
  %i[note role].each { |name| assert_equal "", refused_name(FoLodger.new, name) }
  assert_raises(ActiveModel::UnknownAttributeError) { FoGuest.new(admin: true) }
end

test "a method that a class below makes private is no template's, and a rule above still reads it" do
  assert_equal "[1, 2]|n", view("<%= form.list %>|<%= form.note %>", FoStaff.new(note: "n"))
  %w[list note].each do |name|
    assert_includes assert_raises(StandardError) { view("<%= form.#{name} %>", FoGuest.new(note: "n")) },
                    "undefined method '#{name}' for FoGuest"
  end
  field = "<%= form_with model: form, url: '/x' do |f| %><%= f.text_field :note %><% end %>"
  assert_includes view(field, FoStaff.new(note: "n")), "value=\"n\""
  assert !view(field, FoGuest.new(note: "n")).include?("value=\"n\"")
  [FoGuest.new, FoLodger.new].each { |form| assert_equal ["Note can't be blank"], messages(form, :noted) }
  assert_equal [], messages(FoLodger.new(note: "n"), :noted)
end

test "an attribute declared again is listed once" do
  assert_equal %w[admin age expires], FoGuest.attribute_names
  assert_equal 4, FoLodger.new.age
end

test "a concern of app/forms" do
  assert_equal ["Phone is too long (maximum is 5 characters)"], messages(FoStaff.new(phone: "123456"))
  assert_equal "tel:12", FoGuest.new(phone: "12").dial
end

test "new(attributes: ...), to_model, to_partial_path and human_attribute_name(default:)" do
  form = FoForm::Import.new(attributes: { data: 1, kind: "a" })
  assert_equal 1, form.data
  assert_equal "a", form.kind
  assert_raises(ActiveModel::UnknownAttributeError) { FoForm::Import.new(attributes: { zip: 1 }) }
  assert form.to_model.equal?(form)
  assert_equal "fo_form/imports/import", form.to_partial_path
  assert_equal "Given", FoStaff.human_attribute_name(:role, default: "Given")
  assert_equal "Role", FoStaff.human_attribute_name(:role, default: :nowhere)
  assert_includes assert_raises(ArgumentError) { FoStaff.human_attribute_name(:role, count: 2) }, "not count:"
end

test "%{value} of errors.add is what the form's method of that name answers, public or not" do
  texts = lambda do |form, name|
    form.errors.clear
    form.errors.add(name, message: "%{value}")
    form.errors[name][0].to_s
  end
  staff = FoStaff.new(role: "cook", note: "n", admin: "1")
  assert_equal %w[cook n true 3], %i[role note admin age].map { |name| texts.call(staff, name) }
  assert_equal ["", "", "[1, 2]"], %i[rank badge list].map { |name| texts.call(staff, name) }
  guest = FoGuest.new(note: "n", badge: "b", expires: "2026-01-02")
  assert_equal ["n", "b", "4", "2026-01-02", "[1, 2]"],
               %i[note badge age expires list].map { |name| texts.call(guest, name) }
  assert_raises(NoMethodError) { texts.call(guest, :nowhere) }
  # gen cannot name what a module of nobody's gives, but asks the class above.
  lodger = FoLodger.new(role: "r", expires: "2026-01-02")
  assert_equal ["r", "[1, 2]", "2026-01-02", ""], %i[role list expires nowhere].map { |name| texts.call(lodger, name) }
end

test "message: of errors.add" do
  form = FoStaff.new
  form.errors.add(:role, :blank, message: "is gone")
  form.errors.add(:role, :too_long, message: "has %{count} of %{attribute}", count: 3)
  form.errors.add(:role, :nowhere, message: :taken)
  form.errors.add(:role, "as it is", message: "not this")
  assert_equal ["is gone", "has 3 of Role", "has already been taken", "as it is"], form.errors[:role]
  assert_includes assert_raises(ArgumentError) { form.errors.add(:role, :blank, message: 5) }, "message: of errors.add"
  form = FoStaff.new
  form.role = "cook"
  form.errors.add(:role, message: "is required")
  form.errors.add(:role, :inclusion, message: "%{value} is none")
  assert_equal ["Role is required", "Role cook is none"], form.errors.full_messages
  assert_includes assert_raises(NoMethodError) { form.errors.add(:nowhere, message: "%{value}") }, "nowhere"
  # A text of the locale files for that very attribute comes first.
  I18n.install_dictionary(FormTexts.resolver, FormTexts.list_resolver)
  form = FoForm::Import.new
  form.errors.add(:kind, :inclusion, message: "other")
  form.errors.add(:data, :inclusion, message: "other")
  assert_equal ["Sort is no sort", "Data other"], form.errors.full_messages
  I18n.install_dictionary(FormTexts.none, FormTexts.list_resolver)
end

# What gen refuses, or tells of, when it sees the class.
class FoUnread < FoLate
end

test "a class below a form that gen has not read says so" do
  assert_includes assert_raises(ArgumentError) { FoUnread.new(title: "t").valid? },
                  "FoUnread is no form object that gen has read"
end

test "ActiveModel::Validations alone: new takes what the class says" do
  assert_equal ["X can't be blank"], messages(FoPlain.new)
  assert_equal [], messages(FoPlain.new(1))
  assert_equal ["X can't be blank"], messages(FoBare.new)
  assert_includes assert_raises(ArgumentError) { FoBare.new(x: 1) }, "given 1, expected 0"
  assert_raises(NoMethodError) { FoBare.new.assign_attributes(x: 1) }
end

test "a rule whose name gen could not read" do
  %i[title gone].each { |name| FoLate.validates name, presence: true }
  assert_includes assert_raises(NoMethodError) { FoLate.new.valid? }, "undefined method 'gone' for an instance of FoLate"
end

test "a concern's attributes, rules and methods" do
  member = FoMember.new(id: 3, nick: "abcd")
  assert_equal "ABCD", member.shout
  assert_equal ["Nick is too long (maximum is 3 characters)"], messages(member)
  assert_equal ["Nick can't be blank"], messages(FoMember.new, :named)
end

test "a copy has attributes of its own" do
  form = FoTypes.new(s: "a")
  copy = form.dup
  copy.s = "b"
  assert_equal "a", form.s
  assert_equal "b", copy.s
  copy.list << 2
  copy.s << "c"
  assert_equal [1], form.list
  assert_equal "bc", copy.s
  refused = FoRules.new(name: "a", plan: "gold")
  refused.valid?
  again = refused.dup
  assert again.errors.empty?
  again.name = "abc"
  assert !again.valid?
  assert_equal 2, refused.errors.count
  assert_equal 1, again.errors.count
end

test "names and messages of a locale file, under activemodel" do
  assert_equal "Data", FoForm::Import.human_attribute_name(:data)
  assert_equal "More", FoForm::SubImport.human_attribute_name("more_id")
  I18n.install_dictionary(FormTexts.resolver, FormTexts.list_resolver)
  assert_equal "Sort", FoForm::Import.human_attribute_name(:kind)
  assert_equal ["Sort is no sort"], messages(FoForm::Import.new(data: 1, kind: "z"), :special)
  # A subclass has the texts of the class above it where it has none.
  assert_equal ["Sort is no sort of ours"], messages(FoForm::SubImport.new(more: "abc", data: "x", kind: "z"), :special)
  assert_equal ["Ex can't be blank"], messages(FoBare.new)
  assert_equal ["X can't be blank"], messages(FoPlain.new)
  I18n.install_dictionary(FormTexts.none, FormTexts.list_resolver)
end

test "form_with has the form's values, and names them after its class" do
  form = FoForm::Import.new(data: "a<b", kind: "x")
  html = view("<%= form_with model: form, url: '/imports' do |f| %><%= f.label :data %><%= f.text_field :data %>" \
              "<%= f.select :kind, ['x', 'y'] %><%= f.submit %><% end %>", form)
  assert_includes html, "<form action=\"/imports\" accept-charset=\"UTF-8\" method=\"post\">"
  assert_includes html, "<label for=\"fo_form_import_data\">Data</label>"
  assert_includes html, "<input type=\"text\" name=\"fo_form_import[data]\" id=\"fo_form_import_data\" value=\"a&lt;b\">"
  assert_includes html, "<option selected=\"selected\" value=\"x\">x</option>"
  # A reader without a writer, and a method of the class.
  assert_includes view("<%= form_with model: form, url: '/x' do |f| %><%= f.text_field :label %><% end %>", FoRules.new),
                  "value=\"good\""
end

test "fields_for names the fields of address_attributes=, one for each object of a list" do
  one = "<%= form_with model: form, url: '/x' do |f| %><%= f.fields_for :address do |a| %><%= a.text_field :title %>" \
        "<% end %><% end %>"
  assert_includes view(one, FoOrder.new(address_attributes: { title: "Street" })),
                  "<input type=\"text\" name=\"fo_order[address_attributes][title]\" " \
                  "id=\"fo_order_address_attributes_title\" value=\"Street\">"
  assert !view(one, FoOrder.new).include?("address")
  many = one.sub(":address", ":lines")
  html = view(many, FoOrder.new(lines: [FoLate.new(title: "a"), FoLate.new(title: "b")]))
  assert_includes html, "name=\"fo_order[lines_attributes][0][title]\" id=\"fo_order_lines_attributes_0_title\" value=\"a\""
  assert_includes html, "name=\"fo_order[lines_attributes][1][title]\" id=\"fo_order_lines_attributes_1_title\" value=\"b\""
  # Without the writer, the object given is named after the attribute.
  assert_includes assert_raises(StandardError) { view(one.sub(":address", ":gone"), FoOrder.new) }, "undefined method 'gone'"
  assert_includes view(one.sub(":address", ":nick"), FoMember.new), "name=\"fo_member[nick][title]\""
end

# A record beside the form objects.
class FoDraft < Cybertrain::Model
  def model_name = "FoDraft"
  def read_attribute(name) = name == :id ? id : nil
  def call_view_method(name) = name == :title ? "T" : nil
  def attribute_or_method?(name) = name == :title
end

test "the fields of a new record write no id" do
  html = view("<%= fields_for :draft, form do |f| %><%= f.hidden_field :id %><%= f.text_field :title %><% end %>", FoDraft.new)
  assert_equal "<input type=\"hidden\" name=\"draft[id]\" id=\"draft_id\">" \
               "<input type=\"text\" name=\"draft[title]\" id=\"draft_title\" value=\"T\">", html
end

test "form_with shows the errors" do
  form = FoForm::Import.new
  form.valid?
  html = view("<%= form_with model: form, url: '/imports' do |f| %><% form.errors.full_messages.each do |m| %>" \
              "<li><%= m %></li><% end %><%= form.errors[:data].first %><% end %>", form)
  assert_includes html, "<li>Data can&#39;t be blank</li>can&#39;t be blank"
end

test "a template reads the public methods" do
  assert_equal "good|", view("<%= form.label %>|<%= form.name %>", FoRules.new)
  assert_equal "false FoRules", view("<%= form.persisted? %> <%= form.model_name %>", FoRules.new)
  assert_equal "new_fo_member", view("<%= dom_id(form) %>", FoMember.new)
  assert_equal "fo_member_3 3", view("<%= dom_id(form) %> <%= form.id %>", FoMember.new(id: 3))
end

class FoImportsController < Cybertrain::Controller
  def create
    form = FoForm::Import.new(params.expect(fo_form_import: [:data, :kind]))
    form.validate!(:special)
    render json: { data: form.data }
  rescue ActiveModel::ValidationError => e
    render json: e.model.errors, status: :unprocessable_entity
  end
end

def posted(body)
  headers = { "host" => "example.test", "content-type" => "application/x-www-form-urlencoded" }
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("POST", "/imports", headers, body))
  ctx.params = sent(body)
  c = FoImportsController.new(ctx)
  c.process(:create) { |x| x.create }
  "#{c.response.status} #{c.response.body}"
end

test "a controller answers with the form's errors" do
  assert_equal "200 {\"data\":\"1\"}", posted("fo_form_import[data]=1&fo_form_import[kind]=following")
  assert_equal "422 {\"data\":[\"can't be blank\"],\"kind\":[\"is not included in the list\"]}",
               posted("fo_form_import[kind]=z")
end

Cybertrain::Test.run!
