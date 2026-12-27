# cybertrain-test: standalone -- it loads the models of test/fixtures/gen_nested, whose Post other tests define too
require "cybertrain/test"
require "cybertrain/db"
require "cybertrain/model"
require "cybertrain/schema"
require "cybertrain/router"
require "cybertrain/controller"
require "cybertrain/rails_names"
require "cybertrain/generator/url_support"
require_relative "support/log_capture"
require_relative "support/schema_tables"

# The parameters as a Rails controller reads them (docs/design.md D266):
# `params[:x]` of any kind, fetch and dig, permitted parameters read by Symbol
# or String, expect and require answering values, and what a model does with
# parameters, permitted or not. Rails 8.1's
# ActionController::Parameters settles every answer; a comment names the
# places that differ. On the models of test/fixtures/gen_nested; SQLite is
# FFI, so the snapshot comes from the compiled binary (NOTES rule 23).
require_relative "fixtures/gen_nested/db/schema"
require_relative "fixtures/gen_nested/gen/models/author"
require_relative "fixtures/gen_nested/gen/models/bio"
require_relative "fixtures/gen_nested/gen/models/comment"
require_relative "fixtures/gen_nested/gen/models/post"
require_relative "fixtures/gen_nested/gen/models/summary"
require_relative "fixtures/gen_nested/app/models/author"
require_relative "fixtures/gen_nested/app/models/bio"
require_relative "fixtures/gen_nested/app/models/comment"
require_relative "fixtures/gen_nested/app/models/post"
require_relative "fixtures/gen_nested/app/models/summary"

Cybertrain::DB.connect(":memory:", size: 1)
Cybertrain::DB.with { |c| c.exec_script(SchemaTables.create_sql(Cybertrain::Schema.current)) }

def sent(text) = Cybertrain::Query.parse(text)

def png(name) = Cybertrain::UploadedFile.new(name, "image/png", "x".b)

# ---- reading ---------------------------------------------------------------

test "params[:x] answers whatever was sent: a String, a level, a list, records, nil" do
  p = sent("id=5&user[name]=Ann&user[address][city]=Rome&tags[]=a&tags[]=b&e=")
  assert_equal "5", p[:id]
  assert_equal "5", p["id"]
  assert_equal 6, p[:id].to_i + 1
  assert_equal "Ann", p[:user][:name]
  assert_equal "Rome", p["user"]["address"]["city"]
  assert_equal ["a", "b"], p[:tags]
  assert p[:tags].include?("b")
  assert_equal "A,B", p[:tags].map { |t| t.upcase }.join(",")
  assert_equal "", p[:e]
  assert_nil p[:none]
  assert_nil p[:user][:none]
end

test "x[][a]=1 is an Array of Params, split as Rack splits it; numeric keys stay a level" do
  p = sent("items[][n]=1&items[][m]=2&items[][n]=3&items[][t][]=q&items[][t][]=r&items[][at][x]=9&rows[0][n]=7&rows[1][n]=8")
  assert_equal 2, p[:items].size
  assert_equal ["1", "3"], p[:items].map { |item| item[:n] }
  assert_equal "2", p[:items][0][:m]
  assert_equal ["q", "r"], p[:items][1][:t]
  assert_equal "9", p[:items][1][:at][:x]
  assert_equal "8", p[:rows]["1"][:n]
  assert_equal ["0", "1"], p[:rows].keys
  assert_equal "{\"items\"=>[{\"n\"=>\"1\", \"m\"=>\"2\"}, {\"n\"=>\"3\", \"t\"=>[\"q\", \"r\"], \"at\"=>{\"x\"=>\"9\"}}], " \
               "\"rows\"=>{\"0\"=>{\"n\"=>\"7\"}, \"1\"=>{\"n\"=>\"8\"}}}", p.inspect
end

test "files: one, several, and a record's" do
  p = Cybertrain::Params.new
  p.set_upload_path(["user", "avatar"], png("me.png"))
  p.set_upload_path(["photos", ""], png("a.png"))
  p.set_upload_path(["photos", ""], png("b.png"))
  p.set_upload_path(["docs", "", "file"], png("1.png"))
  p.set_path(["docs", "", "title"], "One")
  p.set_upload_path(["docs", "", "file"], png("2.png"))
  assert_equal "me.png", p[:user][:avatar].original_filename
  assert_equal ["a.png", "b.png"], p[:photos].map { |f| f.original_filename }
  assert_equal ["1.png", "2.png"], p[:docs].map { |d| d[:file].original_filename }
  assert_equal "One", p[:docs][0][:title]
  assert_equal "me.png", p.require(:user).expect(:avatar).original_filename
  assert_equal 2, p.expect(photos: []).size
  assert_equal "2.png", p.expect(docs: [[:file, :title]])[1][:file].original_filename
end

test "many records cost no more than their pairs, and a limit still counts them" do
  text = +"a=1"
  4000.times { text << "&r[][k]=1" }
  assert_equal 4000, sent(text)[:r].size
  100.times { text << "&r[][k]=1" }
  assert_raises("QueryTooMany") { sent(text) }
end

test "fetch: the value, a default, a block; else ParameterMissing" do
  p = sent("page=3&user[name]=Ann")
  assert_equal "3", p.fetch(:page)
  assert_equal "3", p.fetch(:page, 1)
  assert_equal 1, p.fetch(:none, 1)
  assert_nil p.fetch(:none, nil)
  assert_equal [], p.fetch(:none, [])
  assert_equal "none?", p.fetch(:none) { |k| "#{k}?" }
  assert_equal({ "name" => "Ann" }, p.fetch(:user, {}).permit(:name))
  assert_equal({}, p.fetch(:none, {}).permit(:name))
  assert_equal "param is missing or the value is empty or invalid: none", assert_raises("ParameterMissing") { p.fetch(:none) }
end

test "dig: levels, items by number, nil where Rails would raise for a wrong kind" do
  p = sent("user[address][city]=Rome&items[][n]=1&tags[]=a&id=1")
  assert_equal "Rome", p.dig(:user, :address, :city)
  assert_equal "Rome", p.dig("user", "address", "city")
  assert_equal "1", p.dig(:items, 0, :n)
  assert_equal "a", p.dig(:tags, 0)
  assert_nil p.dig(:none, :a, :b)
  assert_nil p.dig(:id, :a)
  assert_nil p.dig(:tags, :a)
end

test "key? and its names, keys, each, slice, except, delete, dup, compact_blank" do
  p = sent("a=1&b=&t[]=x&u[n]=A&w=+")
  assert p.key?(:a) && p.has_key?("a") && p.include?(:t) && p.member?(:u)
  refute p.include?(:z)
  assert_equal ["a", "b", "w", "t", "u"], p.keys
  seen = []
  p.each { |k, v| seen << "#{k}:#{v}" }
  p.each_pair { |k, _v| seen << k }
  assert_equal ["a:1", "b:", "w: ", "t:[\"x\"]", "u:{\"n\"=>\"A\"}", "a", "b", "w", "t", "u"], seen
  assert_equal ["a", "u"], p.slice(:a, "u", :z).keys
  assert_equal ["b", "w", "t"], p.except("a", :u).keys
  assert_equal ["a", "t", "u"], p.compact_blank.keys
  copy = p.dup
  assert_equal "1", copy.delete(:a)
  assert_nil copy.delete(:a)
  copy[:t] << "y"
  assert_equal "1", p[:a]
  assert_equal ["x"], p[:t]
  assert p.present?
  refute p.blank?
  assert Cybertrain::Params.new.blank?
end

test "merge, reverse_merge and params[:x] = v" do
  p = sent("a=1&q=x")
  merged = p.merge(a: 2, page: 3)
  assert_equal "2", merged[:a]
  assert_equal "3", merged[:page]
  assert_equal "1", p[:a]
  assert_equal "1", p.reverse_merge(a: 9, per: 5)[:a]
  assert_equal "5", p.with_defaults(per: 5)["per"]
  p[:local] = "1"
  p[:n] = 5
  p[:gone] = nil
  p[:u] = { name: "Ann", tags: ["a", 1] }
  p[:list] = [{ n: 1 }, { n: 2 }]
  p[:file] = png("f.png")
  assert_equal "5", p[:n] # Rails keeps the Integer
  assert p.key?(:gone)
  assert_nil p[:gone]
  assert_equal ["a", "1"], p[:u][:tags]
  assert_equal "2", p[:list][1][:n]
  assert_equal "f.png", p[:file].original_filename
  assert_raises("ArgumentError") { p[:bad] = Object.new }
end

test "to_h raises until permitted; to_unsafe_h has everything" do
  p = sent("a=1&u[n]=A&items[][n]=1")
  assert_equal "unable to convert unpermitted parameters to hash", assert_raises("UnfilteredParameters") { p.to_h }
  assert_equal({ "a" => "1", "u" => { "n" => "A" }, "items" => [{ "n" => "1" }] }, p.to_unsafe_h)
  assert_equal "A", p.to_unsafe_h[:u][:n]
  refute p.permitted?
  all = p.dup.permit!
  assert all.permitted?
  assert all.slice(:a).permitted? && all.merge(b: 1).permitted?
  assert_equal "1", all.to_h[:a]
  # nor is a level of the original, which the copy does not share
  refute p[:u].permitted?
  all[:mine] = { x: 1 }
  assert_equal "1", all.to_h[:mine][:x]
  all[:raw] = p[:u]
  assert all.permitted?
  assert_raises("UnfilteredParameters") { all.to_h }
  refute p.permitted?
end

# ---- strong parameters -----------------------------------------------------

test "permit answers a Hash read by Symbol or String, nested levels too" do
  h = sent("t=Hi&meta[source]=rss&meta[x]=1&admin=1").permit(:t, meta: [:source])
  assert h.is_a?(Hash)
  assert_equal "Hi", h[:t]
  assert_equal "Hi", h["t"]
  assert_equal "rss", h[:meta][:source]
  assert_equal "rss", h.dig(:meta, "source")
  assert_nil h[:admin]
  assert_equal({ "t" => "Hi", "meta" => { "source" => "rss" } }, h)
  assert_equal "{\"t\":\"Hi\",\"meta\":{\"source\":\"rss\"}}", JSON.generate(h)
end

test "Symbol and String keys are one key in every method of permitted parameters" do
  h = sent("t=Hi&n=1").permit(:t, :n)
  assert_equal({ "t" => "No", "n" => "1", "user_id" => 3 }, h.merge(t: "No", user_id: 3))
  assert_equal({ "t" => "Hi", "n" => "1", "x" => 1 }, h.reverse_merge(t: "No", x: 1))
  assert_equal({ "n" => "1" }, h.except(:t))
  assert_equal({ "n" => "1" }, h.slice("n", :z))
  assert h.key?(:t) && h.key?("t") && h.include?(:n) && !h.key?(:z)
  assert_equal "Hi", h.fetch(:t)
  assert_equal "d", h.fetch(:z, "d")
  assert_equal "zz", h.fetch(:z) { |k| k + k }
  assert_raises("ParameterMissing") { h.fetch(:z) }
  h[:t] = "New"
  h["extra"] = 1
  assert_equal ["t", "n", "extra"], h.keys
  assert_equal "New", h.delete("t")
  assert_nil h.delete(:t)
  assert_equal "1", h.to_h[:n]
  assert h.permitted?
  assert_equal ["n=1", "extra=1"], h.map { |k, v| "#{k}=#{v}" }
end

test "the copies a block makes are still read by Symbol" do
  h = sent("a=1&b=&c=3").permit(:a, :b, :c)
  assert_equal "1", h.reject { |_k, v| v.empty? }[:a]
  assert_equal ["a", "c"], h.compact_blank.keys
  assert_equal "3", h.compact_blank[:c]
  assert_equal "1!", h.transform_values { |v| "#{v}!" }[:a]
  assert_equal "3", h.select { |k, _v| k == "c" }[:c]
  assert_equal "3", h.filter { |k, _v| k == "c" }[:c]
  assert_equal "1", h.transform_keys { |k| "#{k}#{k}" }[:aa]
  h[:n] = nil
  assert_equal ["a", "b", "c"], h.compact.keys
  assert_equal "1", h.compact[:a]
end

test "every other method that takes or gives a key takes a Symbol for a String" do
  h = sent("a=1&b=2&c=3").permit(:a, :b, :c)
  assert_equal ["1", nil, "2"], h.values_at(:a, :z, "b")
  assert_equal ["1", "2"], h.fetch_values(:a, "b")
  assert_raises("ParameterMissing") { h.fetch_values(:a, :z) }
  assert_equal ["b", "2"], h.assoc(:b)
  assert_nil h.assoc(:z)
  assert_equal "9", h.store(:a, "9")
  h.update(b: "8", d: "4")
  assert_equal ["a", "b", "c", "d"], h.keys
  assert_equal "9 8", "#{h["a"]} #{h["b"]}"
  h.reverse_merge!(a: "no", e: "5")
  assert_equal "9 5", "#{h[:a]} #{h[:e]}"
  taken = h.extract!(:e, :z)
  assert_equal({ "e" => "5" }, taken)
  refute h.key?(:e)
  assert_equal({ "a" => "9" }, h.to_h.slice!(:a))
  h.delete_if { |k, _v| k == "d" }
  h.replace(x: "1")
  assert_equal "1", h["x"]
  assert_equal ["x"], h.keys
  assert h.any? { |k, v| k == "x" && v == "1" }
end

test "to_h with a block makes the pairs it answers" do
  p = sent("p[title]=x&p[n]=1")
  pairs = p.require(:p).permit(:title, :n).to_h { |k, v| ["my_#{k}".to_sym, "#{v}!"] }
  assert_equal({ "my_title" => "x!", "my_n" => "1!" }, pairs)
  assert_equal "x!", pairs[:my_title]
  assert_raises("UnfilteredParameters") { p.to_h { |k, v| [k, v] } }
  assert_equal "1?", p[:p].permit!.to_h { |k, v| [k, "#{v}?"] }[:n]
end

test "parameters as JSON: an object when permitted, else UnfilteredParameters" do
  p = sent("p[title]=x&p[tags][]=a&p[at][n]=1&items[][n]=1")
  assert_raises("UnfilteredParameters") { p[:p].to_json }
  assert_raises("UnfilteredParameters") { JSON.generate(p[:p]) }
  assert_raises("UnfilteredParameters") { JSON.generate({ "x" => p[:p] }) }
  assert_equal "{\"title\":\"x\",\"tags\":[\"a\"],\"at\":{\"n\":\"1\"}}", JSON.generate(p[:p].dup.permit!)
  assert_equal "x", JSON.parse(p[:p].dup.permit!.to_json)["title"]
  assert_equal "{\"at\":{\"n\":\"1\"}}", JSON.generate(p[:p].permit(at: [:n]))
end

test "merging unpermitted parameters raises instead of letting them through" do
  p = sent("a=1&admin=1")
  assert_raises("UnfilteredParameters") { p.permit(:a).merge(p) }
  assert_raises("UnfilteredParameters") { p.permit(:a).reverse_merge(p) }
  assert_raises("UnfilteredParameters") { p.dup.permit!.merge(p) }
  assert_raises("UnfilteredParameters") { p.permit(:a).merge!(p) }
end

test "permit: any keys below, one key without its Array, Arrays flattened, records" do
  p = sent("s[a]=1&s[b][]=2&s[c][d]=3&r[content]=hi&r[x]=1&t=T&i[][n]=1&i[][m]=2&i[][n]=3&f[0][n]=4&f[1][m]=5")
  assert_equal({ "s" => { "a" => "1", "b" => ["2"], "c" => { "d" => "3" } } }, p.permit(s: {}))
  assert_equal "3", p.permit(s: {})[:s][:c][:d]
  assert_equal({ "r" => { "content" => "hi" } }, p.permit(r: :content))
  assert_equal({ "s" => { "c" => { "d" => "3" } } }, p.permit(s: { c: [:d] }))
  assert_equal({ "t" => "T", "r" => { "x" => "1" } }, p.permit([:t, { r: [:x] }]))
  assert_equal({ "i" => [{ "n" => "1" }, { "n" => "3" }] }, p.permit(i: [:n]))
  assert_equal({ "i" => [{ "n" => "1" }, { "n" => "3" }] }, p.permit(i: [[:n]]))
  assert_equal({ "f" => { "0" => { "n" => "4" }, "1" => {} } }, p.permit(f: [[:n]]))
  assert_equal({ "f" => { "1" => { "m" => "5" } } }, p.permit(f: { "1" => [:m] }))
  # another kind than the one permitted is left out
  assert_equal({}, p.permit(:s, :i, t: [], r: [], i: {}))
  assert_equal({}, p.permit(t: {}, r: [[:content]]))
end

test "expect answers the values themselves" do
  p = sent("id=5&e=a%40b&user[name]=Ann&user[admin]=1&ids[]=1&ids[]=2&r[content]=hi&items[][n]=1&items[][n]=2&f[0][n]=3")
  assert_equal "5", p.expect(:id)
  id, email = p.expect(:id, :e)
  assert_equal "5 a@b", "#{id} #{email}"
  user = p.expect(user: [:name])
  assert_equal "Ann", user[:name]
  assert_equal({ "name" => "Ann" }, user)
  assert_equal ["1", "2"], p.expect(ids: [])
  assert_equal({ "content" => "hi" }, p.expect(r: :content))
  assert_equal [{ "n" => "1" }, { "n" => "2" }], p.expect(items: [[:n]])
  assert_equal({ "0" => { "n" => "3" } }, p.expect(f: [[:n]]))
  both = p.expect(:id, user: [:name], ids: [])
  assert_equal "5", both[0]
  assert_equal "Ann", both[1][:name]
  assert_equal 3, both.size
end

test "one pair of brackets is one level in expect: numbered records need [[...]], *_attributes aside" do
  p = sent("post[0][title]=x&form[title]=t&form[comments_attributes][0][body]=c&form[rows][0][n]=1&a[0][n]=1&a[x]=2")
  assert_raises("ParameterMissing") { p.expect(post: [:title]) }
  assert_equal({ "0" => { "title" => "x" } }, p.expect(post: [[:title]]))
  assert_equal({ "title" => "t", "comments_attributes" => { "0" => { "body" => "c" } }, "rows" => {} },
               p.expect(form: [:title, rows: [:n], comments_attributes: [:body]]))
  # permit takes both; any numbered level makes a level one of records
  assert_equal({ "a" => { "0" => { "n" => "1" } } }, p.permit(a: [:n, :x]))
end

test "expect answers a wrong shape with ParameterMissing" do
  p = sent("id[]=1&user=x&ids=1&blank=+&items[][n]=1&lvl[a]=1&empty[]=")
  assert_equal "param is missing or the value is empty or invalid: id", assert_raises("ParameterMissing") { p.expect(:id) }
  assert_raises("ParameterMissing") { p.expect(user: [:name]) }
  assert_raises("ParameterMissing") { p.expect(ids: []) }
  assert_raises("ParameterMissing") { p.expect(:blank) }
  assert_raises("ParameterMissing") { p.expect(:none) }
  assert_raises("ParameterMissing") { p.expect(:lvl) }
  assert_raises("ParameterMissing") { p.expect(lvl: [:b]) }
  assert_raises("ParameterMissing") { p.expect(lvl: [[:a]]) }
  # one pair of brackets is one level: a list of records needs two
  assert_raises("ParameterMissing") { p.expect(items: [:n]) }
  assert_equal "none", assert_raises("ParameterMissing") { p.expect(lvl: [:a], none: []) }.split.last
  assert_equal [""], p.expect(empty: [])
end

test "require answers a scalar, a level, a list; several keys an Array" do
  p = sent("id=5&user[name]=Ann&ids[]=1&e=&w=+")
  assert_equal "5", p.require(:id)
  assert_equal "Ann", p.require(:user)[:name]
  assert_equal ["1"], p.required(:ids)
  id, ids = p.require([:id, :ids])
  assert_equal "5", id
  assert_equal ["1"], ids
  assert_equal "param is missing or the value is empty: e", assert_raises("ParameterMissing") { p.require(:e) }
  assert_raises("ParameterMissing") { p.require(:w) }
  assert_raises("ParameterMissing") { p.require([:id, :none]) }
  # Rails too: a String has no permit (expect answers this with 400)
  assert_raises("NoMethodError") { p.require(:id).permit(:name) }
end

# ---- models ----------------------------------------------------------------

test "every method of a model that takes attributes takes permitted parameters" do
  form = sent("post[title]=T&post[admin]=1&post[comments_attributes][0][body]=c")
  attrs = form.expect(post: [:title, comments_attributes: [[:body]]])
  post = Post.create!(attrs)
  assert_equal "T", post.title
  assert_equal ["c"], Comment.where(post_id: post.id).to_a.map { |c| c.body }
  titles = form.require(:post).permit(:title)
  assert_equal "T", Post.new(titles).title
  assert Post.create(titles).persisted?
  assert post.update(titles.merge(title: "U"))
  assert_equal "U", post.reload.title
  post.update!("title" => "V")
  post.assign_attributes(titles)
  assert_equal "T", post.title
  assert_equal "W", Post.find_or_create_by(titles.merge(title: "W")).title
  assert_equal "Y", Post.find_or_initialize_by(titles.merge(title: "Y")).title
  assert_equal 1, Post.where(sent("title=W&x=1").permit(:title)).count
  assert_equal 1, Post.where(title: "W").update_all(titles.merge(title: "Z"))
  assert_equal 1, Post.insert_all([titles.merge(title: "I")]).size
  Post.upsert(titles.merge(id: post.id, title: "Up"), conflict: [:id], update: { title: "excluded.title" })
  assert_equal "Up", post.reload.title
  post.update_columns(titles.merge(title: "Col"))
  assert_equal "Col", post.reload.title
  comment = post.comments.create!(sent("body=made&post_id=99").permit(:body))
  assert_equal post.id, comment.post_id
  assert_equal "built", post.comments.build(sent("body=built").permit(:body)).body
end

test "records sent as a list, or as JSON, make nested records" do
  p = sent("post[title]=L&post[comments_attributes][][body]=a&post[comments_attributes][][body]=b")
  post = Post.create!(p.expect(post: [:title, comments_attributes: [[:body]]]))
  assert_equal ["a", "b"], Comment.where(post_id: post.id).order(:id).to_a.map { |c| c.body }
  json = Cybertrain::Params.new
  Cybertrain::JsonBody.fill_text(json, "{\"post\":{\"title\":\"J\",\"comments_attributes\":[{\"body\":\"c\"},{\"body\":\"d\"}]}}")
  post = Post.create!(json.require(:post).permit(:title, comments_attributes: [:body]))
  assert_equal ["c", "d"], Comment.where(post_id: post.id).order(:id).to_a.map { |c| c.body }
end

test "unpermitted parameters raise ForbiddenAttributesError in every one of them" do
  p = sent("post[title]=T&post[comments_attributes][0][body]=c")
  raw = p[:post]
  post = Post.create!(title: "Safe")
  count = Post.count
  assert_raises("ForbiddenAttributesError") { Post.new(raw) }
  assert_raises("ForbiddenAttributesError") { Post.create(raw) }
  assert_raises("ForbiddenAttributesError") { Post.create!(raw) }
  assert_raises("ForbiddenAttributesError") { post.update(raw) }
  assert_raises("ForbiddenAttributesError") { post.update!(raw) }
  assert_raises("ForbiddenAttributesError") { post.assign_attributes(raw) }
  assert_raises("ForbiddenAttributesError") { post.update_columns(raw) }
  assert_raises("ForbiddenAttributesError") { post.comments.build(raw) }
  assert_raises("ForbiddenAttributesError") { post.comments.create(raw) }
  assert_raises("ForbiddenAttributesError") { post.comments.create!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where.not(raw) }
  assert_raises("ForbiddenAttributesError") { Post.find_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.exists?(raw) }
  assert_raises("ForbiddenAttributesError") { Post.find_or_create_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.find_or_initialize_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(id: post.id).update_all(raw) }
  assert_raises("ForbiddenAttributesError") { Post.insert_all([raw]) }
  assert_raises("ForbiddenAttributesError") { Post.upsert(raw, conflict: [:id]) }
  assert_raises("ForbiddenAttributesError") { Post.new(title: "x", comments_attributes: raw[:comments_attributes]) }
  assert_equal count, Post.count
  assert_equal "Safe", post.reload.title
  # none is no attribute, as in Rails; permit! takes all of them
  assert_equal "", Post.new(Cybertrain::Params.new).title.to_s
  assert_equal "T", Post.new(p.dup.permit![:post]).title
  mixed = Cybertrain::Params.new.permit!
  mixed[:comments_attributes] = raw[:comments_attributes]
  assert_raises("ForbiddenAttributesError") { Post.new(mixed) }
end

test "only a Hash is attributes: a list or a String would let the client pick what to blank" do
  post = Post.create!(title: "Safe")
  list = sent("post[]=title&post[]=id")[:post]
  text = sent("post=title")[:post]
  message = "when assigning attributes, you must pass a Hash as an argument, Array passed"
  assert_equal message, assert_raises("ArgumentError") { post.update(list) }
  assert_raises("ArgumentError") { post.update(text) }
  assert_raises("ArgumentError") { post.assign_attributes(list) }
  assert_raises("ArgumentError") { post.update_columns(list) }
  assert_raises("ArgumentError") { Post.new(list) }
  assert_raises("ArgumentError") { Post.new(text) }
  assert_raises("ArgumentError") { Post.create(list) }
  assert_raises("ArgumentError") { post.comments.build(list) }
  assert_raises("ArgumentError") { Post.where(id: post.id).update_all(list) }
  assert_raises("ArgumentError") { Post.upsert(list, conflict: [:id]) }
  assert_raises("ArgumentError") { Post.where.not(list) }
  assert_raises("ArgumentError") { Post.insert_all(list) }
  assert_raises("ForbiddenAttributesError") { Post.insert_all(sent("a[title]=1")[:a]) }
  assert_raises("ForbiddenAttributesError") { Post.insert_all(sent("a[][title]=1")[:a]) }
  assert_equal "Safe", post.reload.title
end

test "a level or a file is no bind of a SQL fragment; a list is one of IN (?)" do
  Post.create!(title: "Safe")
  level = sent("a[x]=1")[:a]
  assert_raises("ArgumentError") { Post.where("title <> ?", level) }
  assert_raises("ArgumentError") { Post.where("title <> :t", t: level) }
  assert_raises("ArgumentError") { Post.where("title <> :x", level) }
  assert_raises("ArgumentError") { Post.where(["title <> ?", level]) }
  assert_raises("ArgumentError") { Post.where.not("title = ?", level) }
  assert_raises("ArgumentError") { Post.where("title NOT IN (?)", sent("a[][x]=1")[:a]) }
  assert_raises("ArgumentError") { Post.where("title NOT IN (?)", [png("x.png")]) }
  assert_raises("ArgumentError") { Post.delete_by("title <> ?", level) }
  assert_raises("ArgumentError") { Post.sanitize_sql_array(["title <> ?", level]) }
  assert_raises("ArgumentError") { Post.having_sql("COUNT(*) > ?", [level]) }
  assert_raises("ArgumentError") { Post.where(title: "Safe").update_all(["title = ?", level]) }
  assert_raises("ArgumentError") { Post.where(title: "Safe").update_all_sql("title = ?", [level]) }
  assert_raises("ArgumentError") { Post.where(title: "Safe").update_all_sql("title = ?", [png("x.png")]) }
  assert_raises("ArgumentError") { Post.where("title <> ?", png("x.png")) }
  assert_raises("ArgumentError") { Post.where("title <> ?", sent("p[a][x]=1").require(:p).permit(a: [:x])[:a]) }
  assert_raises("ArgumentError") { Post.where_sql("title <> ?", [{ "x" => "1" }]) }
  names = sent("a[]=Safe&a[]=zz")[:a]
  safe = Post.where(title: "Safe").count
  assert_equal safe, Post.where("title IN (?)", names).count
  assert_equal safe, Post.where("title IN (:names)", names: names).count
  assert_equal 1, Post.where("title = :title", sent("title=Safe&x=1").permit(:title)).limit(1).to_a.size
end

test "find, find_by and where with whatever a client sent: no crash, no wider query" do
  Comment.where("1 = 1").delete_all
  Post.where("1 = 1").delete_all
  a = Post.create!(title: "a")
  Post.create!(title: "b")
  assert_equal a.id, Post.find(sent("id=#{a.id}")[:id]).id
  list = sent("id[]=#{a.id}&t[]=a&t[]=zz")
  # As in Rails, a list of ids finds a list of records.
  assert_equal [a.id], Post.find(list[:id]).map { |post| post.id }
  assert_raises("RecordNotFound") { Post.find(sent("id[]=#{a.id}&id[]=0")[:id]) }
  assert_equal a.id, Post.find_by(id: list[:id]).id
  assert_equal 1, Post.where(title: list[:t]).count
  level = sent("id[x]=#{a.id}&t[x]=a&r[][x]=a")
  assert_raises("RecordNotFound") { Post.find(level[:id]) }
  assert_nil Post.find_by(id: level[:id])
  assert_equal 0, Post.where(title: level[:t]).count
  assert_equal 0, Post.where.not(title: level[:t]).count
  assert_equal 0, Post.where(title: level[:r]).count
  assert_equal 0, Post.where.not(title: level[:r]).count
  assert_equal 0, Post.where(posts: { title: level[:t] }).count
  assert_equal 0, Post.where(title: sent("t=")[:none]).count
  assert_nil Post.find_by(id: png("x.png"))
  assert_raises("RecordNotFound") { Post.find(nil) }
  assert_raises("RecordNotFound") { Post.find(png("x.png")) }
  assert_raises("RecordNotFound") { Post.find(sent("id[][x]=1")[:id]) }
end

test "a level, records or a file as a condition match no row, in every method that takes one" do
  Comment.where("1 = 1").delete_all
  Post.where("1 = 1").delete_all
  a = Post.create!(title: "a")
  b = Post.create!(title: "b")
  comment = Comment.create!(post_id: a.id, body: "c")
  bad = Cybertrain::Params.new
  bad[:level] = sent("x=a")
  bad[:records] = [sent("x=a")]
  bad[:file] = png("x.png")
  bad[:files] = [png("x.png")]
  bad.keys.each do |kind|
    value = bad[kind]
    counts = [
      Post.where(title: value).count, Post.where.not(title: value).count, Post.where(id: a.id).rewhere(id: value).count,
      Post.merge(where: { title: value }).count, Post.merge(Post.where(title: value)).count,
      Post.where("posts.title" => value).count, Post.where.not("posts.title" => value).count,
      Comment.where(post: value).count, Comment.where.not(post: value).count,
      Comment.joins(:post).where(post: { title: value }).count, Comment.joins(:post).where.not(post: { title: value }).count,
      Comment.joins(:post).where("posts.title" => value).count,
      Post.delete_by(title: value), Post.destroy_by(id: value).size, Post.delete(value),
      Post.where(title: value).update_all(title: "gone"), Comment.increment_counter(:post_id, value),
      Comment.update_counters(value, post_id: 1), Post.in_order_of(:title, kind.end_with?("s") ? value : [value]).count
    ]
    assert_equal "#{kind} #{Array.new(counts.size) { 0 }}", "#{kind} #{counts}"
    refute Post.exists?(title: value), kind
    assert_nil Post.find_by(title: value)
    assert_raises("RecordNotFound") { Post.find_sole_by(title: value) }
    assert_raises("RecordNotFound") { Post.find_by!(title: value) }
    assert_raises("RecordNotFound") { Post.destroy(value) }
    assert_raises("ArgumentError") { Post.excluding(value) }
    # The id is asked for, and no record can have it.
    assert_raises("ArgumentError") { Post.find_or_create_by(id: value) }
    assert_raises("ArgumentError") { Post.find_or_initialize_by(id: value) }
    assert_raises("ArgumentError") { Post.where(id: value).update_all({}) }
  end
  assert_equal 0, Post.where(id: sent("n[x]=1")[:n]..).count
  assert_raises("RecordNotFound") { Post.update(sent("id[x]=1")[:id], title: "x") }
  assert_raises("ArgumentError") { Post.update(sent("id[]=#{a.id}")[:id], title: "x") }
  assert_raises("ArgumentError") { Post.in_order_of(:title, sent("t[a]=1")[:t]) }
  assert_equal ["a", "b"], Post.order(:id).to_a.map { |post| post.title }
  assert_equal [a.id, b.id], Post.order(:id).ids
  assert_equal a.id, comment.reload.post_id
end

test "the finders and writers under Rails' names take permitted parameters" do
  Comment.where("1 = 1").delete_all
  Post.where("1 = 1").delete_all
  attrs = sent("title=T&admin=1").permit(:title)
  post = Post.find_or_create_by!(attrs)
  assert_equal "T", post.title
  assert_equal post.id, Post.find_or_create_by!(attrs).id
  assert_equal post.id, Post.find_sole_by(attrs).id
  assert_equal 1, Post.where(title: "zz").rewhere(attrs).count
  assert_equal 1, Post.merge(where: attrs).count
  assert_equal 0, Post.where.not(attrs).count
  assert_equal "A", Post.create_or_find_by(attrs.merge(title: "A")).title
  assert_equal "B", Post.create_or_find_by!(attrs.merge(title: "B")).title
  assert_equal "C", Post.where(title: "none").first_or_create(attrs.merge(title: "C")).title
  assert_equal "D", Post.where(title: "none").first_or_create!(attrs.merge(title: "D")).title
  assert_equal "E", Post.where(title: "none").first_or_initialize(attrs.merge(title: "E")).title
  assert_equal "U", Post.update(post.id, attrs.merge(title: "U")).title
  assert_equal 1, Post.insert(attrs.merge(title: "I")).size
  assert_equal 1, Post.insert!(attrs.merge(title: "J")).size
  assert_equal 1, Post.upsert_all([attrs.merge(title: "K")]).size
  Post.upsert(attrs.merge(id: post.id, title: "V"))
  assert_equal "V", post.reload.title
  assert_equal ["V", "A", "B", "C", "D", "I", "J", "K"], Post.order(:id).to_a.map { |each| each.title }
  assert_equal 1, Post.delete_by(sent("title=I&x=1").permit(:title))
  assert_equal 1, Post.destroy_by(sent("title=J&x=1").permit(:title)).size
  assert_equal 1, Post.where(sent("title=V").permit!).count
  assert_equal "P", Post.find_or_create_by(sent("title=P").permit!).title
end

test "and refuse unpermitted ones, a list and a String" do
  p = sent("post[title]=T&list[]=title&list[]=id&text=title&none=")
  raw = p[:post]
  post = Post.create!(title: "Safe")
  count = Post.count
  assert_raises("ForbiddenAttributesError") { Post.find_or_create_by!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.create_or_find_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.create_or_find_by!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(title: "none").first_or_create(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(title: "none").first_or_create!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(title: "none").first_or_initialize(raw) }
  assert_raises("ForbiddenAttributesError") { Post.update(post.id, raw) }
  assert_raises("ForbiddenAttributesError") { Post.insert(raw) }
  assert_raises("ForbiddenAttributesError") { Post.insert!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.upsert(raw) }
  assert_raises("ForbiddenAttributesError") { Post.upsert(raw, unique_by: :id) }
  assert_raises("ForbiddenAttributesError") { Post.upsert_all([raw]) }
  assert_raises("ForbiddenAttributesError") { Post.where(id: post.id).update_counters(raw) }
  assert_raises("ForbiddenAttributesError") { Post.update_counters(post.id, raw) }
  assert_raises("ForbiddenAttributesError") { Post.find_by!(raw) }
  assert_raises("ForbiddenAttributesError") { Post.find_sole_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.delete_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.destroy_by(raw) }
  assert_raises("ForbiddenAttributesError") { Post.where(id: post.id).rewhere(raw) }
  assert_raises("ForbiddenAttributesError") { Post.merge(where: raw) }
  assert_raises("ArgumentError") { Post.merge(raw) }
  [p[:list], p[:text]].each do |given|
    assert_raises("ArgumentError") { Post.find_or_create_by!(given) }
    assert_raises("ArgumentError") { Post.create_or_find_by(given) }
    assert_raises("ArgumentError") { Post.create_or_find_by!(given) }
    assert_raises("ArgumentError") { Post.where(title: "none").first_or_create(given) }
    assert_raises("ArgumentError") { Post.where(title: "none").first_or_create!(given) }
    assert_raises("ArgumentError") { Post.where(title: "none").first_or_initialize(given) }
    assert_raises("ArgumentError") { Post.update(post.id, given) }
    assert_raises("ArgumentError") { Post.insert(given) }
    assert_raises("ArgumentError") { Post.insert!(given) }
    assert_raises("ArgumentError") { Post.upsert(given) }
    assert_raises("ArgumentError") { Post.upsert_all([given]) }
    assert_raises("ArgumentError") { Post.where(id: post.id).update_counters(given) }
  end
  assert_equal count, Post.count
  assert_equal "Safe", post.reload.title
end

test "a value of another kind given to one attribute is its text, never an error" do
  post = Post.new(title: sent("t[]=a")[:t])
  assert_equal "[\"a\"]", post.title
  post.title = sent("t[x]=a")[:t]
  assert post.save
  assert_equal "{\"x\"=>\"a\"}", post.reload.title
end

# ---- in a controller ---------------------------------------------------------

class ParamsRailsController < ActionController::Base
  protect_from_forgery with: :null_session

  rescue_from "ActiveModel::ForbiddenAttributesError" do |c, e|
    c.render plain: "forbidden #{e.class.name}", status: 400
  end

  def show
    render plain: "#{params[:controller]} #{params[:action]} #{params[:id]} #{params.key?(:controller)}"
  end

  def name_of = render(plain: "#{params[:user][:name]}")
  def expected = render(plain: "id #{params.expect(:id)}")
  def made = render(plain: Post.new(params[:post]).title.to_s)
  def path = render(plain: Cybertrain::Gen.with_options("/posts", params.permit(:q, :page).merge(page: 2)))
  def asked = render(json: params.permit(:q, tags: []))
  def boom = raise("boom")
end

def answer(action, query, id = "")
  out = ""
  capture_log { out = answer_of(action, query, id) }
  out
end

def answer_of(action, query, id)
  ctx = Cybertrain::Context.new(Cybertrain::Request.new("GET", "/x", {}, "", "127.0.0.1", "HTTP/1.1"))
  ctx.params = sent(query)
  ctx.params.set_value("id", id) unless id.empty?
  controller = ParamsRailsController.new(ctx)
  begin
    controller.process(action) do |c|
      case action
      when :show then c.show
      when :name_of then c.name_of
      when :expected then c.expected
      when :made then c.made
      when :path then c.path
      when :asked then c.asked
      else c.boom
      end
    end
  rescue StandardError => e
    return Cybertrain::ClientError.status_for(e).to_s
  end
  "#{ctx.response.status} #{ctx.response.body}"
end

test "params[:controller] and params[:action] name the action, whatever the client sends" do
  assert_equal "200 params_rails show 7 true", answer(:show, "action=evil&controller[x]=1", "7")
end

test "a wrong kind in an action: 400 through expect, 500 for a String read as a level, as Rails" do
  assert_equal "200 Ann", answer(:name_of, "user[name]=Ann")
  assert_equal "500", answer(:name_of, "user=x")
  assert_equal "500", answer(:name_of, "")
  assert_equal "200 id 3", answer(:expected, "id=3")
  assert_equal "400 param is missing or the value is empty or invalid: id", answer(:expected, "id[]=3")
  assert_equal "400 forbidden Cybertrain::ForbiddenAttributesError", answer(:made, "post[title]=T")
end

test "permitted parameters go into a path helper and into render json:" do
  assert_equal "200 /posts?q=a+b&page=2", answer(:path, "q=a+b&page=1&admin=1")
  assert_equal "200 {\"q\":\"x\",\"tags\":[\"a\"]}", answer(:asked, "q=x&tags[]=a&evil=1")
end

Cybertrain::Test.run!
