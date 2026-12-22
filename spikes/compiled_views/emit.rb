# Emits one Ruby method per template of an application, from the AST the
# interpreter runs: the prototype backend measured for docs/design.md D225
# (issue #479). Not a Spinel program and not part of gen: CRuby runs it.
#
#   ruby -I REPO spikes/compiled_views/emit.rb APP_DIR [COPIES] > compiled_views.rb
#
# COPIES: the methods of every template written that many times under other
# names, to measure what a larger application's would add to a build.
#
# It covers what examples/blog's templates use and stops with the template and
# line at anything else. The methods go into the application's
# ApplicationHelpers (as Rails' go into the view class), so a helper known by
# name is called directly instead of through helper_call's `case`. What is
# decided here rather than per render: which names are locals, the arm of
# helper_call a name takes, a lazy `t(".x")` key, argument lists made of
# literals, and that a helper answering a SafeString needs no escaping.
# Values stay untyped, as in the interpreter: view_assigns is a Hash.
#
# Left out, each in the prototype's favour: the "name:line:" prefix of an
# error, and a partial reading a block local of its caller without
# declaring it.
require "cybertrain/template/engine"
require "cybertrain/template/helpers"

class ViewCompiler
  INode = Cybertrain::Template::INode
  Helpers = Cybertrain::Template::Helpers

  # Helpers whose answer is always a SafeString: printed as it is.
  SAFE = %w[link_to button_to form_with select_tag options_for_select render csrf_meta_tags csp_meta_tag
            stylesheet_link_tag javascript_importmap_tags time_tag t turbo_stream_from].freeze
  BINARY = { INode::K_EQ => "==", INode::K_NEQ => "!=" }.freeze

  def initialize(app, repo, copies)
    @app = app
    @copies = copies
    source = File.read(File.join(repo, "cybertrain/template/helpers.rb"))
    # The one-line arms of Helpers#helper_call: name => the call it makes.
    @arms = {}
    source.scan(/^        when ((?:"[^"]+"(?:, )?)+) then (.+)$/) do |names, call|
      names.scan(/"([^"]+)"/) { |(name)| @arms[name] ||= call }
    end
    @arms["render"] = nil
    @arms["csp_meta_tag"] = "csp_meta_tag"
    @arms["javascript_importmap_tags"] = "javascript_importmap_tags(\"application\")"
    routes = File.read(File.join(app, "gen/routes.rb"))
    @paths = routes[/module UrlHelpers.*/m].scan(/def (\w+_path)\(/).flatten
    controllers = File.read(File.join(app, "gen/controllers.rb"))
    @controller_helpers = controllers.scan(/^      when "([a-z_]+[?]?)"$|^    when "([a-z_]+[?]?)"$/).flatten.compact.uniq
    @app_helpers = File.read(File.join(app, "gen/helpers.rb")).scan(/^      (\w+)\(args/).flatten - ["super"]
    components = File.read(File.join(app, "gen/components.rb"))
    @component_locals = components.scan(/def view_assigns\n\s+\{(.*?)\}/m).flat_map { |(h)| h.scan(/"(\w+)" =>/).flatten } + ["content"]
    @constants = []
    @methods = []
    @blocks = []
    @temp = 0
  end

  def run
    files = Dir[File.join(@app, "app/views/**/*.erb")].sort.map { |f| [f.delete_prefix(File.join(@app, "app/views/")), f] }
    files += Dir[File.join(@app, "app/components/**/*.erb")].sort.map { |f| ["__components/" + f.delete_prefix(File.join(@app, "app/components/")), f] }
    names = (0...@copies).flat_map do |copy|
      files.map { |name, path| template(name, File.read(path), copy.zero? ? "" : "copy#{copy}/") }
    end
    puts <<~RUBY
      # Written by spikes/compiled_views/emit.rb. Do not edit.
      require_relative "compiled_backend"

      class ApplicationHelpers < Cybertrain::Template::Helpers
      #{@constants.join("\n")}

        def compiled_view(name, env, interp)
          case name
      #{names.map { |name, meth| "    when #{name.inspect} then #{meth}(env, interp)" }.join("\n")}
          else raise ArgumentError, "no compiled view \#{name}"
          end
        end

        def compiled_block(id, env, arg, interp)
          case id
      #{@blocks.map { |id| "    when #{id} then compiled_block_#{id}(env, arg, interp)" }.join("\n")}
          else raise ArgumentError, "no compiled block"
          end
        end

      #{@methods.join("\n\n")}
      end
    RUBY
  end

  private

  def template(name, source, copy)
    parsed = Cybertrain::Template::Template.parse(source, name)
    @name = name
    @scope = Helpers.lazy_scope(name)
    @env_locals = parsed.locals + (name.start_with?("__components/") ? @component_locals : [])
    @block_locals = []
    name = copy + name
    meth = "view_" + name.sub(/\.erb\z/, "").gsub(/\W/, "_")
    define("#{meth}(env, interp)", parsed.nodes)
    [name, meth]
  end

  def define(signature, nodes)
    saved = [@lines, @indent]
    @lines = []
    @indent = "    "
    line "out = String.new"
    statements(nodes)
    line "out"
    @methods << "  def #{signature}\n#{@lines.join("\n")}\n  end"
    @lines, @indent = saved
  end

  def line(text) = @lines << "#{@indent}#{text}"

  def nest
    @indent += "  "
    yield
    @indent = @indent[0..-3]
  end

  def temp = "v#{@temp += 1}"

  def refuse(node, what) = abort("#{@name}:#{node.iline}: the prototype does not compile #{what}")

  def statements(nodes)
    nodes.each { |n| statement(n) }
  end

  def statement(n)
    case n.ikind
    when INode::K_TEXT then line "out << #{n.istr.dump}"
    when INode::K_OUT then output(n.ia)
    when INode::K_IF, INode::K_UNLESS
      yes, no = n.ikind == INode::K_IF ? [n.ikids, n.ikids2] : [n.ikids2, n.ikids]
      line "if #{condition(n.ia)}"
      nest { statements(yes) }
      unless no.empty?
        line "else"
        nest { statements(no) }
      end
      line "end"
    when INode::K_EACH then each_loop(n)
    when INode::K_BLOCK_CALL then line "out << #{helper(n.ia, block(n))}.to_s"
    else refuse(n, "statement kind #{n.ikind}")
    end
  end

  def output(n)
    value = expression(n)
    if n.ikind == INode::K_CALL && n.ia.ikind == INode::K_NONE && SAFE.include?(n.istr)
      line "out << #{value}.to_s"
    else
      line "out << interp.to_output(#{value})"
    end
  end

  def condition(n) = "interp.truthy?(#{expression(n)})"

  def each_loop(n)
    refuse(n, "each_with_index or two parameters") if n.iint == 1 || n.inames.size != 1 || !n.ipairs.empty?
    items = temp
    index = temp
    line "#{items} = #{expression(n.ia)}"
    line "case #{items}"
    line "when Array"
    nest do
      line "#{index} = 0"
      line "while #{index} < #{items}.size"
      nest do
        line "#{n.inames[0]} = #{items}[#{index}]"
        @block_locals.push(n.inames[0])
        statements(n.ikids)
        @block_locals.pop
        line "#{index} += 1"
      end
      line "end"
    end
    line "else raise ArgumentError, \"each needs an Array\""
    line "end"
  end

  # The body of `helper do |x| ... end` is a method of its own, reached
  # through CompiledInterpreter#capture by its number; what it reads of the
  # template's locals comes from env.
  def block(n)
    id = @blocks.size + 1
    @blocks << id
    outer = @block_locals
    @block_locals = n.inames.dup
    define("compiled_block_#{id}(env, #{n.inames[0] || "arg"}, interp)", n.ikids)
    @block_locals = outer
    @constants << "  BLOCK_#{id} = Cybertrain::CompiledViews.block(#{id})"
    "BLOCK_#{id}"
  end

  def expression(n)
    case n.ikind
    when INode::K_STR then n.istr.dump
    when INode::K_INT then n.iint.to_s
    when INode::K_SYM then n.isym.inspect
    when INode::K_NIL then "nil"
    when INode::K_TRUE then "true"
    when INode::K_FALSE then "false"
    when INode::K_IVAR then "env[#{n.istr.dump}]"
    when INode::K_LVAR
      if @block_locals.include?(n.istr) then n.istr
      elsif @env_locals.include?(n.istr) then "env[#{n.istr.dump}]"
      else helper(n, "nil")
      end
    when INode::K_INDEX then "interp.index_value(#{expression(n.ia)}, #{expression(n.ib)})"
    when INode::K_ARRAY then list(n.ikids)
    when INode::K_HASH then hash(n.ipairs, n.ikids)
    when INode::K_CALL
      return helper(n, "nil") if n.ia.ikind == INode::K_NONE
      refuse(n, "a block, keywords or &. on a method call") if n.iint == 1 || n.ib.ikind != INode::K_NONE
      recv = expression(n.ia)
      return "interp.read_value(#{recv}, #{n.isym.inspect}, #{n.istr.dump})" if n.ikids.empty? && n.ipairs.empty?

      "call_object_method(#{recv}, #{n.isym.inspect}, #{n.istr.dump}, #{list(n.ikids)}, #{keywords(n)}, nil, interp, env)"
    when *BINARY.keys then "(#{expression(n.ia)} #{BINARY[n.ikind]} #{expression(n.ib)})"
    when INode::K_NOT then "!#{condition(n.ia)}"
    else refuse(n, "expression kind #{n.ikind}")
    end
  end

  def literal?(n) = [INode::K_STR, INode::K_INT, INode::K_SYM, INode::K_NIL, INode::K_TRUE, INode::K_FALSE].include?(n.ikind)

  # An Array of untyped values; one of literals alone is a constant.
  def list(nodes)
    return "NO_ARGS" if nodes.empty?

    if nodes.all? { |n| literal?(n) }
      name = "ARGS_#{@constants.size}"
      @constants << "  #{name} = Cybertrain::CompiledViews.args"
      nodes.each { |n| @constants << "  #{name} << #{expression(n)}" }
      return name
    end
    values = nodes.map { |n| expression(n) }
    name = temp
    line "#{name} = Cybertrain::CompiledViews.args"
    values.each { |v| line "#{name} << #{v}" }
    name
  end

  def keywords(n) = hash(n.ipairs, n.ikids2)

  def hash(keys, nodes)
    return "NO_KEYWORDS" if keys.empty?

    if nodes.all? { |v| literal?(v) }
      name = "KEYWORDS_#{@constants.size}"
      @constants << "  #{name} = Cybertrain::Cast.empty_hash"
      keys.each_with_index { |key, i| @constants << "  #{name}[#{key.dump}] = #{expression(nodes[i])}" }
      return name
    end
    values = nodes.map { |v| expression(v) }
    name = temp
    line "#{name} = Cybertrain::Cast.empty_hash"
    keys.each_with_index { |key, i| line "#{name}[#{key.dump}] = #{values[i]}" }
    name
  end

  def helper(n, block)
    name = n.istr
    if name == "yield"
      refuse(n, "yield with a name") unless n.ikids.empty?
      return "env[\"__content\"]"
    end
    if @paths.include?(name)
      refuse(n, "path options") unless n.ipairs.empty?
      return "#{name}(#{n.ikids.map { |a| expression(a) }.join(", ")})"
    end
    return "#{name}(#{n.ikids.map { |a| expression(a) }.join(", ")})" if @app_helpers.include?(name)

    args = lazy_key(n) || list(n.ikids)
    kwargs = keywords(n)
    if name == "render"
      return "render_component_helper(#{kwargs}, #{block}, interp, env)" if n.ikids.empty? && n.ipairs.include?("component")

      return "render_helper(#{args}, #{kwargs}, interp, env)"
    end
    arm = @arms[name]
    if arm
      call = arm.gsub(/\b(args|kwargs|block|name)\b/) { { "args" => args, "kwargs" => kwargs, "block" => block, "name" => name.dump }[$1] }
      return "(#{call})"
    end
    return "@controller.call_helper_method(#{name.dump}, #{args}, #{kwargs})" if @controller_helpers.include?(name)

    "helper_call(#{name.dump}, #{args}, #{kwargs}, #{block}, interp, env)"
  end

  # t(".title") in articles/index is t("articles.index.title").
  def lazy_key(n)
    return nil unless n.istr == "t" && n.ikids.size == 1 && n.ikids[0].ikind == INode::K_STR && n.ikids[0].istr.start_with?(".")

    name = "ARGS_#{@constants.size}"
    @constants << "  #{name} = Cybertrain::CompiledViews.args"
    @constants << "  #{name} << #{(@scope + n.ikids[0].istr).dump}"
    name
  end
end

abort "usage: ruby -I REPO emit.rb APP_DIR [COPIES]" unless [1, 2].include?(ARGV.size)
ViewCompiler.new(ARGV[0], File.expand_path("../..", __dir__), ARGV.fetch(1, "1").to_i).run
