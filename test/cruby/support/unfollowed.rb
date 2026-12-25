# Ruby that runs as it stands and that the check must not object to, though it
# leads away from what the lines alone seem to say (test/cruby/
# check_unfollowed.rb). Each part is a file of its own there; its last class
# has a `run`.

# == alias: an Array changed by another name of it

class PAlias
  attr_reader :rows
  def initialize = @rows = Article.recent.to_a
  def go
    rows.map! { |a| a.comments.first }
    @rows.map { |c| c.commenter }
  end
  def kw
    list = Article.recent.to_a
    other = list
    other.map! { |a| a.comments.first }
    list.first.commenter
  end
  def self.fill(into:) = into.replace(Comment.all.to_a)
  def kw2
    list = Article.recent.to_a
    PAlias.fill(into: list)
    list.first.commenter
  end
  def self.run = [new.go, new.kw, new.kw2]
end

# == classnew: a class made of another

class PReport
  def source = Article
  def names = source.pluck_str(:commenter)
end
PCommentReport = Class.new(PReport) do
  def source = Comment
end
class PClassnew
  def self.run = PCommentReport.new.names
end

# == defined: methods and columns that are asked for first

class PDefined
  def self.run
    a = Article.first
    x = defined?(a.subtitle) ? a.subtitle : a.title
    y = Article.column_names.include?("subtitle") ? Article.order(:subtitle).to_a.size : 0
    z = a.methods.include?(:subtitl) ? a.subtitl : "no"
    [x, y, z]
  end
end

# == defon: a method of a class given to it from outside

def Article.hello_there = "hi #{count}"
class PDefon
  def self.run = Article.hello_there
end

# == deleg: a model's aliases

class Comment
  alias author commenter
  alias_method :writer, :commenter
end
class PDeleg
  def self.run
    c = Comment.first
    [c.author, c.writer]
  end
end

# == dsl: a block that runs as another object

class PSettings
  def initialize = @source = Article
  def configure(&block)
    instance_eval(&block)
    self
  end
  def names = @source.pluck_str(:commenter)
end
class PDsl
  def self.run = PSettings.new.configure { @source = Comment }.names
end

# == dsl2: one method that writes and reads

class PSettings2
  def source(model = nil)
    @source = model if model
    @source || Article
  end
end
class PDsl2
  def self.run
    s = PSettings2.new
    s.source(Comment)
    s.source.pluck_str(:commenter)
  end
end

# == dsm: a method of one object

class PDsm
  def self.run
    a = Article.first
    a.define_singleton_method(:loud) { title.upcase }
    a.loud
  end
end

# == ewi: enumerators: pairs, though the items are records

class PEwi
  def self.run
    a = Article.recent.to_a.each_with_index.select { |article, i| i.even? }.map { |pair| pair.first.title }
    b = Article.recent.to_a.each_with_index.to_a
    b.each { |pair| pair.last }
    c = Article.recent.to_a.each_with_index.max_by { |article, i| i }
    [a, c.first.title, c.last]
  end
end

# == extend: a module's variable, shared with what it extends

module PRows
  def source = @source ||= Article
  def names = source.pluck_str(:commenter)
end
class PExtend
  extend PRows
  @source = Comment
  def self.run = names
end

# == extendobj: one object extended

module PCommentish
  def source = Comment
end
class PPlain
  def source = Article
  def names = source.pluck_str(:commenter)
end
class PExtendobj
  def self.run = PPlain.new.extend(PCommentish).names
end

# == extmodel: a module that extends a subclass

class PBase
  def self.model = Article
  def self.rows = model.order(:id).to_a.map { |r| r.title }
end
module PCommentSource
  def model = Comment.where(id: 1)
end
class PSource2 < PBase
  extend PCommentSource
end
class PBase2
  def self.model = Article
  def self.names = model.pluck_str(:commenter)
end
module PCommentSource2
  def model = Comment
end
class PExtmodel < PBase2
  extend PCommentSource2
  def self.run = names
end

# == idx: items replaced by a multiple assignment

class PIdx
  def self.run
    rows = Article.recent.to_a
    rows[0], rows[1] = Comment.first, Comment.last
    rows.first.commenter
  end
end

# == nested: Arrays taken apart by a block's parameters

class PNested
  def self.run
    lists = Article.all.to_a.map { |a| a.comments.to_a }
    lists.each { |first, *_rest| first.increment(:article_id, 0) }
    lists.map { |first, *_rest| first.reload.commenter }
  end
end

# == prepend: a module put before the class

module PFromComments
  def source = Comment
end
class PPrepend
  prepend PFromComments
  def source = Article
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == redefine: a class method defined in either branch

class PRedefine
  if ENV["ARTICLES"]
    def self.source = Article
  else
    def self.source = Comment
  end
  def self.names = source.pluck_str(:commenter)
  def self.run = names
end

# == redefine2: a method defined in either branch

class PRedefine2
  if ENV["ARTICLES"].nil?
    def source = Comment
  else
    def source = Article
  end
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == refine: a refinement

module PRefined
  refine Article do
    def shout = title.upcase
  end
end
using PRefined
class PRefine
  def self.run = Article.first.shout
end

# == sclass: a class's variable, written through its writer

class PSclass
  class << self
    attr_accessor :source
  end
  @source = Article
  def self.names = source.pluck_str(:commenter)
  def self.rows = source.order(:commenter).to_a.map { |c| c.commenter }
  def self.run
    self.source = Comment
    [names, rows]
  end
end

# == sclasson: methods opened on a model from another module

module PExt
  class << Article
    def wave_back = "wave #{count}"
  end
end
class PSclasson
  def self.run = Article.wave_back
end

# == sendc: a method that a computed name reaches

class PSendc
  def show_plain(x, full) = full ? x.commenter : x.title
  def go(kind) = send("show_#{kind}", Comment.first, true)
  def direct = show_plain(Article.first, false)
  def self.run = [new.go("plain"), new.direct]
end

# == shadow: a method of a Struct made in the class

class PShadow
  def source = Comment
  Row = Struct.new(:id) do
    def source = Article.find(id)
  end
  def names = source.order(:commenter).to_a.map { |c| c.commenter }
  def self.run = new.names + [Row.new(Article.first.id).source.title]
end

# == singinc: a module a class's singleton includes

module PSearch
  def by_title(t) = where(title: t)
end
class Article
  class << self
    include PSearch
  end
end
class PSinginc
  def self.run = Article.by_title("One").count
end

# == singleton: a method of one record

class PSingleton
  def self.run
    article = Article.first
    def article.shout = title.upcase
    article.shout
  end
end

# == tapbreak: a call whose block breaks with a value

class PTapbreak
  def self.run
    comments = Article.first.tap { |a| break a.comments.to_a }
    hit = Article.all.each { |a| break a if a.title == "Two" }
    [comments.size, hit.reload.title]
  end
end

# == narrow: Arrays and blocks in passing

class PNarrow
  def self.run
    a = Article.first
    r = a
    r = a.comments.first if a.comments.exists?
    kinds = { "article" => Article, "comment" => Comment }
    k = kinds["comment"]
    ids = Article.ids.map { |i| Article.find_by(id: i) }.compact
    ab = Article.recent.to_a + Article.all.to_a
    last = nil
    ab.each { |x| last = x if last.nil? || x.id > last.id }
    acc = Article.all.to_a.inject([]) { |m, x| m << x }
    u = Article.all.to_a.each_slice(2).to_a.first.first.title
    [r.id, k.count, ids.first.title, ab.uniq.size, last.title, acc.size, u, Article.recent.each { |z| z }.size]
  end
end

# == orderws: blanks in an order

class POrderws
  def self.run
    a = Article.order("title\tDESC").to_a.size
    b = Article.order("title
        DESC, id").to_a.size
    [a, b, Article.order(title: "Asc").count, Article.order(nil).count, Article.order("title DESC , id").count,
     Article.order(" title  desc").count]
  end
end

# == cevalother: a class opened from outside

class SBaseA
  def source = Article
  def names = source.pluck_str(:commenter)
end
SBaseA.class_eval do
  def source = Comment
end
class PCevalother
  def self.run = SBaseA.new.names
end

# == defmeth: define_method from outside

class SBaseB
  def source = Article
  def names = source.pluck_str(:commenter)
end
SBaseB.define_method(:source) { Comment }
class PDefmeth
  def self.run = SBaseB.new.names
end

# == aliasm: alias of a method there is

class PAliasm
  def source = Article
  def other = Comment
  alias source other
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == aliasm2: alias_method of a method there is

class PAliasm2
  def source = Article
  def other = Comment
  alias_method :source, :other
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == aliasc: alias in the singleton class

class PAliasc
  class << self
    def source = Article
    def other = Comment
    alias source other
    def names = source.pluck_str(:commenter)
    def run = names
  end
end

# == massassign: writers called by computed names

class PMassassign
  attr_accessor :source
  def initialize(source: Article, **rest)
    @source = Article
    rest.each { |k, v| public_send("#{k}=", v) }
  end
  def fill(h) = h.each { |k, v| send("#{k}=", v) }
  def names = source.pluck_str(:commenter)
  def self.run = new.tap { |x| x.fill(source: Comment) }.names
end

# == ivset: variables set by computed names

class PIvset
  def initialize
    @source = Article
    { source: Comment }.each { |k, v| instance_variable_set("@#{k}", v) }
  end
  def names = @source.pluck_str(:commenter)
  def self.run = new.names
end

# == methobj: a method handed on as a block

class PMethobj
  def show(x) = x.commenter
  def go = Comment.all.to_a.map(&method(:show))
  def self.run = new.go
end

# == procs: what a lambda and a proc are given

class PProcs
  def self.run
    show = ->(x) { x.commenter }
    a = Article.first
    b = proc { |a| a.commenter }.call(Comment.first)
    c = [Comment.first].map { |a; b| b = a; b.commenter }
    [show.(Comment.first), show[Comment.first], b, c, a.title]
  end
end

# == yielder: blocks of the application's own methods

class PYielder
  def each_one = yield(Comment.first)
  def self.with(x) = yield(x, 1)
  def go = each_one { |a| a.commenter }
  def self.run = [new.go, with(Comment.first) { |a, i| a.commenter }]
end

# == loops: values of loops, of catch and of break

class PLoops
  def self.run
    x = while true do break Comment.first end
    y = loop { break Comment.first }
    z = catch(:hit) { Article.all.each { |a| throw :hit, a.comments.first }; Article.first }
    w = Article.first
    for w in Comment.all.to_a do w.commenter end
    [x.commenter, y.commenter, z.commenter, w.commenter]
  end
end

# == methpush: Arrays changed by a Method, by reduce and in tap

class PMethpush
  def self.run
    list = Article.recent.to_a.first(1)
    list.method(:unshift).call(Comment.first)
    b = Article.recent.to_a
    [b, Comment.first].reduce(:<<)
    c = Article.recent.to_a
    c.tap { |l| l.replace(Comment.all.to_a) }
    [list.first.commenter, b.last.commenter, c.first.commenter]
  end
end

# == swap: two variables that change places

class PSwap
  def self.run
    a = Article.first
    b = Comment.first
    a, b = b, a
    c = d = Comment.first
    e = (f = Article.first).comments.first
    [a.commenter, b.title, c.commenter, d.commenter, e.commenter, f.title]
  end
end

# == pattern: a name in a pattern

class PPattern
  def self.run
    a = Article.first
    case { a: Comment.first }
    in { a: } then a.commenter
    end
  end
end

# == patblock: a name in a pattern in a block

class PPatblock
  def self.run
    a = Article.first
    [Comment.first].each { |x| case { a: x }
      in { a: } then a.commenter
      end }
    a.commenter
  end
end

# == superm: an override that calls super

class SParent
  def source = Article
  def names = source.pluck_str(:commenter)
end
class PSuperm < SParent
  def source
    super
    Comment
  end
  def self.run = new.names
end

# == mm: a subclass made in a method

class PMm
  def source = Article
  def self.build
    Class.new(self) do
      define_method(:source) { Comment }
      def names = source.pluck_str(:commenter)
    end
  end
  def self.run = build.new.names
end

# == struct2: a class of a Struct

class SRow < Struct.new(:source)
  def names = source.pluck_str(:commenter)
end
class PStruct2
  def self.run = SRow.new(Comment).names
end

# == structkw: a Struct with keywords

SKw = Struct.new(:source, keyword_init: true) do
  def initialize(source: Article) = super
  def names = source.pluck_str(:commenter)
end
class PStructkw
  def self.run = SKw.new(source: Comment).names
end

# == cvar: class variables

class PCvar
  @@source = Article
  @@source = Comment
  def self.run = @@source.pluck_str(:commenter)
end

# == consts: a constant of a subclass

class PConsts
  SOURCE = Article
  def self.names = self::SOURCE.pluck_str(:commenter)
end
class SConsts < PConsts
  SOURCE = Comment
end
class PConsts
  def self.run = SConsts.names
end

# == inherit: a class method overridden

class SInh
  def self.source = Article
  def self.names = source.pluck_str(:commenter)
end
class PInherit < SInh
  def self.source = Comment
  def self.run = names
end

# == ensurem: ensure, rescue and return

class PEnsurem
  def pick
    return Comment.first if true
    Article.first
  ensure
    1
  end
  def two = begin; Article.first.nope; rescue NoMethodError; Comment.first; end
  def self.run = [new.pick.commenter, new.two.commenter]
end

# == retblock: return in a block

class PRetblock
  def pick
    Article.all.each { |a| a.comments.each { |c| return c } }
    Article.first
  end
  def self.run = new.pick.commenter
end

# == deleg2: a delegator

require "delegate"
class SDeco < SimpleDelegator
  def shout = title.upcase
end
class PDeleg2
  def self.run = SDeco.new(Article.first).shout
end

# == cond: one block for several models

class PCond
  def self.run
    [Article, Comment].map { |m| m == Comment ? m.pluck_str(:commenter) : m.pluck_str(:title) }
  end
end

# == ivwriter: a variable written from outside

class SOwnerX
  attr_writer :source
  def initialize = @source = Article
  def names = @source.pluck_str(:commenter)
end
class PIvwriter
  def self.run
    x = SOwnerX.new
    x.source = Comment
    x.names
  end
end

# == orwrite: an Array filled in another method

class POrwrite
  def initialize = (@list = [])
  def fill
    @list << Comment.first
    @list ||= Article.all.to_a
    self
  end
  def self.run = new.fill.then { |x| x.first.commenter }
  def first = @list.first
end

# == hashdef: Hashes with a default

class PHashdef
  def self.run
    h = Hash.new { |hash, k| hash[k] = Comment.first }
    h[:a] = Article.first
    [h[:b].commenter, h[:a].title, Article.all.to_a.to_h { |a| [a.id, a.comments.first] }.values.first.commenter]
  end
end

# == tapret: then and instance_eval

class PTapret
  def self.run
    a = Article.first.then { |x| x.comments.first }
    b = Article.first.instance_eval { comments.first }
    c = Article.instance_exec(1) { |n| n }
    [a.commenter, b.commenter, c + 1]
  end
end

# == modfn: module_function, and a method after it

module SFn
  module_function
  def source = Article
  def names = source.pluck_str(:commenter)
end
module SFn
  def self.source = Comment
end
class PModfn
  def self.run = SFn.names
end

# == evalstr: methods made of text

class PEvalstr
  def source = Article
  class_eval "def source = Comment"
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == undefm: remove_method

class SUndef
  def source = Comment
end
class PUndefm < SUndef
  def source = Article
  remove_method :source
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == undefn: remove_method beside a singleton class

class SUn
  def source = Comment
end
class PUndefn < SUn
  def source = Article
  class << self
    def go = Article
  end
  remove_method :source
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == included: a method that an included hook defines

module SInc
  def self.included(base)
    base.class_eval do
      def source = Comment
    end
  end
end
class PIncluded
  def source = Article
  include SInc
  def names = source.pluck_str(:commenter)
  def self.run = new.names
end

# == constset: const_set

class PConstset
  def self.source = SThing
  def self.run = source.pluck_str(:commenter)
end
class PConstset
  Article2 = Comment
  const_set(:SThing, Comment)
end

# == curry: a curried method

class PCurry
  def self.show(a, b = Article.first) = b.commenter
  def self.run = method(:show).curry(2)[1][Comment.first]
end

# == argfwd: arguments passed on

class PArgfwd
  def self.outer(...) = inner(...)
  def self.inner(x) = x.commenter
  def self.star(*a) = inner(*a)
  def self.run
    inner(Comment.first)
    [outer(Comment.first), star(Comment.first)]
  end
end

# == reassign: a parameter that is tested and replaced

class PReassign
  def show(x)
    x = x.comments.first if x.is_a?(Article)
    x.commenter
  end
  def two(x)
    y = x
    y = y.comments.first unless y.respond_to?(:commenter)
    y.commenter
  end
  def self.run = [new.show(Article.first), new.two(Article.first)]
end

# == kindcase: values told apart by class

class PKindcase
  def self.name_of(x)
    return x.commenter if Comment === x
    return x.title if x.class == Article
    x.class.name == "Comment" ? x.commenter : x.title
  end
  def self.run = [name_of(Article.first), name_of(Comment.first)]
end

# == safenav: values that may be nil

class PSafenav
  def self.run
    a = Article.first
    [a&.comments&.first&.commenter, (a if a.title)&.title, Article.find_by(title: "zz")&.title,
     a.comments.first.then { _1.commenter }]
  end
end

# == memo: an Array a method keeps, changed by its caller

class PMemo
  def rows = @rows ||= Article.recent.to_a
  def go
    rows.map! { |a| a.comments.first }
    @rows.first.commenter
  end
  def self.run = new.go
end

# == memo2: an Array an assignment gives

class PMemo2
  def fill = (@rows = Article.recent.to_a)
  def go
    fill.map! { |a| a.comments.first }
    @rows.first.commenter
  end
  def self.run = new.go
end

# == assignchain: two names given in one assignment

class PAssignchain
  def self.run
    a = b = Article.recent.to_a
    a.map! { |x| x.comments.first }
    (c = Article.recent.to_a).map! { |x| x.comments.first }
    [b.first.commenter, c.first.commenter]
  end
end

# == methonly: an Array changed by a Method of it

class PMethonly
  def self.run
    list = Article.recent.to_a
    list.method(:unshift).call(Comment.first)
    list.first.commenter
  end
end

# == redonly: an Array changed by reduce

class PRedonly
  def self.run
    list = Article.recent.to_a
    [list, Comment.first].reduce(:push)
    list.last.commenter
  end
end

# == freshown: a method of a common name that gives what it holds

class SBag
  def initialize = @rows = Article.recent.to_a
  def values = @rows
  def names = @rows.map { |r| r.commenter }
end
class PFreshown
  def self.run
    bag = SBag.new
    bag.values.map! { |a| a.comments.first }
    bag.names
  end
end

# == supercls: arguments changed on the way to super

class SSup
  def self.show(x) = x.title
  def shown(x) = x.title
end
class SSub < SSup
  def self.show(x) = x.is_a?(Comment) ? super(x.article) : super
  def shown(x) = super(x.article)
end
class PSupercls
  def self.run = [SSub.show(Comment.first), SSub.new.shown(Comment.first)]
end

# == splatblock: Arrays taken apart in all ways

class PSplatblock
  def self.run
    rows = Article.all.to_a.map { |a| [a, a.comments.to_a] }
    x = rows.map { |a, (c, *d)| c.commenter }
    y = rows.map { |(a, cs)| cs.first.commenter }
    z = rows.each_with_index.map { |(a, cs), i| cs.first.commenter }
    w = Article.all.to_a.each_with_object([]) { |a, all| all << a.comments.first }.map { |c| c.commenter }
    v = Article.all.to_a.each_with_object([]) { |a, all| all.push(*a.comments.to_a) }.first.commenter
    [x, y, z, w, v]
  end
end

# == condassign: values of conditions

class PCondassign
  def self.run(flag = true)
    x = if flag then Comment.first else Article.first end
    y = case flag when true then Comment.first else Article.first end
    z = (flag && Comment.first) || Article.first
    w = nil
    w = Comment.first unless w
    v = begin Integer("x") rescue Comment.first end
    u = Article.first and u = Comment.first
    [x.commenter, y.commenter, z.commenter, w.commenter, v.commenter, u.commenter]
  end
end

# == objs: a collection of the application's

class SCart
  include Enumerable
  attr_accessor :items
  def initialize(items) = @items = items
  def each(&) = @items.each(&)
  def <<(x) = (@items << x; self)
end
class PObjs
  def self.run
    cart = SCart.new(Article.recent.to_a.first(1))
    cart << Comment.first
    cart.items = cart.items.reverse
    [cart.first.commenter, cart.map { |x| x.id }, cart.items.first.commenter]
  end
end

# == clsivar: a class's variable set for a while

class PClsivar
  @kind = Article
  class << self
    def kind = @kind
    def kind=(x)
      @kind = x
    end
  end
  def self.with(k)
    old, self.kind = kind, k
    yield
  ensure
    self.kind = old
  end
  def self.names = kind.pluck_str(:commenter)
  def self.run = with(Comment) { names }
end

# == relblock: relations handed to a block

class PRelblock
  def self.scoped(rel = Article.all) = yield(rel)
  def self.run
    r = Article.where(id: 1)
    r = Comment.where(article_id: r.ids) if r
    [scoped { |x| x.count }, scoped(Comment.all) { |x| x.pluck_str(:commenter) }, r.order(:commenter).to_a.size]
  end
end

# == refreshed: a Data with a default

class PRefreshed
  Thing = Data.define(:model) do
    def initialize(model: Article) = super
    def names = model.pluck_str(:commenter)
  end
  def self.run = Thing.new(model: Comment).names
end

# == mapbang: an Array changed by a method it is given to

class SHold
  attr_reader :rows
  def initialize = @rows = Article.recent.to_a.map { |a| a.comments.first }
  def first = @rows.first
end
class PMapbang
  def self.turn(x) = x.map!(&:article)
  def self.run
    h = SHold.new
    turn(h.rows)
    h.first.title
  end
end

# == binds: the values of a SQL text in a variable

class PBinds
  RANGE = [0, 9_999].freeze
  def initialize = @binds = ["One", 0]
  def ivar = Article.where_sql("title = ? AND id > ?", @binds).count
  def self.given(binds) = Article.where_sql("id IN (?, ?)", binds).count
  def self.run
    binds = ["One", 0]
    all = %w[One Two]
    [Article.where_sql("title = ? AND id > ?", binds).count, Article.where_sql("id BETWEEN ? AND ?", RANGE).count,
     Article.where_sql("title IN (?, ?)", all.map(&:to_s)).to_a.size, given(Article.all.ids), new.ivar,
     Comment.having_sql("COUNT(*) >= ?", Article.all.ids.first(1)).count_by(:article_id),
     Article.where_sql("title = ?", [all.first]).count, Article.all.update_all_sql("body = ?", all.last(1))]
  end
end

# == hashalias: an Array changed through the Hash that holds it

class PHashalias
  def self.run
    list = Article.recent.to_a
    held = { rows: list }
    held[:rows].unshift(Comment.first)
    other = [Article.first]
    all = Hash.new { |hash, key| hash[key] = [] }
    all[:x] = other
    all[:x].unshift(Comment.first)
    more = [Article.first]
    lists = {}
    lists[:a] ||= more
    lists[:a].insert(0, Comment.first)
    [list.first.commenter, other.first.commenter, more.first.commenter]
  end
end

# == parenalias: an Array changed by names given in parentheses and conditions

class PParenalias
  def one
    list = [Article.first]
    @rows = (list)
    @rows.unshift(Comment.first)
    list.first.commenter
  end
  def two(yes = true)
    list = [Article.first]
    other = (yes ? list : [])
    other[0] = Comment.first
    list.first.commenter
  end
  def three
    list = [Article.first]
    (list).unshift(Comment.first) << Comment.last
    begin list end.unshift(Comment.last)
    list.first.commenter
  end
  def self.run = [new.one, new.two, new.three]
end

# == readeralias: an Array changed through a reader that several have

class PReaderalias
  class Own
    attr_reader :entries_of
    def initialize = @entries_of = []
  end
  class Lent
    attr_reader :entries_of
    def initialize(list) = @entries_of = list
  end
  def self.run
    list = [Article.first]
    Own.new.entries_of << Comment.first
    Lent.new(list).entries_of.unshift(Comment.first)
    list.first.commenter
  end
end

# == structalias: an Array changed through a member of a Struct

class PStructalias
  Bag = Struct.new(:goods, :errors)
  class Own
    attr_reader :goods
    def initialize = @goods = []
  end
  def self.run
    list = [Article.first]
    bad = [Article.first]
    Own.new.goods << 1
    bag = Bag.new(list, bad)
    bag.goods.unshift(Comment.first)
    bag.errors.unshift(Comment.first)
    [list.first.commenter, bad.first.commenter]
  end
end

# == writeralias: an Array changed by the reader of a variable set from outside

class PWriteralias
  class Bag
    attr_accessor :parcels
    def initialize = @parcels = []
    def put = @parcels.unshift(Comment.first)
  end
  def self.run
    list = [Article.first]
    bag = Bag.new
    bag.parcels = list
    bag.put
    list.first.commenter
  end
end

# == constalias: an Array changed by the name of a constant or a class variable

class PConstalias
  LIST = [Article]
  KEPT = LIST
  @@rows = nil
  def self.run
    KEPT.unshift(Comment)
    list = [Article.first]
    @@rows = list
    @@rows.unshift(Comment.first)
    others = [Article.first]
    $probe_rows = others
    $probe_rows.unshift(Comment.first)
    [LIST.first.first.commenter, list.first.commenter, others.first.commenter]
  end
end

# == spliced: the items of an Array put in the place of another's

class PSpliced
  def self.splice(rows, at, others) = rows[at] = others
  def self.run
    list = Article.recent.to_a
    splice([list].first, 0..0, [Comment.first])
    list.first.commenter
  end
end

# == queried: rows of a query changed under another name

class PQueried
  def self.keep(rows) = (@kept = rows)
  def self.run
    list = Article.recent.to_a
    keep(list)
    @kept.to_a.unshift(Comment.first)
    same = list.to_a
    same.unshift(Comment.last)
    list.first.commenter
  end
end

# == ownscope: a method named like a scope that gives what it holds

class POwnscope
  class Shelf
    def initialize(rows) = @rows = rows
    def recent = @rows
  end
  def self.run
    list = [Article.first]
    Shelf.new(list).recent.to_a.unshift(Comment.first)
    list.first.commenter
  end
end

# == numbers: numbers and names counted on the way

class PNumbers
  def self.add(counts, days)
    days.each { |day| counts[day] += 1 }
    counts["all"] += 1
  end
  def self.run
    dates = [Date.new(2026, 1, 1), nil]
    held = dates
    held[0] += 1
    counts = Hash.new(0)
    add(counts, dates.compact)
    [dates.first.iso8601, counts.size]
  end
end
