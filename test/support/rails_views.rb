# The templates of test/fixtures/rails_views and the snapshots of what Rails
# made of them, read the same way by script/rails-view-parity, which writes
# the snapshots, and test/rails_views.rb, which compares. Not a test program
# itself: script/gate and script/test-shard read test/*.rb only.
#
#   views/<subject>/<case>.html.erb           a case
#   views/<subject>/_<name>.html.erb          a partial of its cases
#   views/layouts/<subject>/<case>.html.erb   the layout of one case, if it has one
#   snapshots/<subject>.expected              what Rails renders, all cases of a subject
#   differ.expected                           what CyberTrain renders, of the cases that differ
#
# A new subject is a new directory under views/. No case prints what differs
# between Ruby versions, such as the `inspect` of a Hash.
#
# The repository takes no white space at the end of a line and no CRLF, so a
# template writes ␠ for a space and ␍ for a carriage return there. Snapshots
# show both the same way.
module RailsViews
  ROOT = "test/fixtures/rails_views"
  DIFFER = "#{ROOT}/differ.expected"
  NO_NEWLINE = "\\ No newline at the end"

  # Every template by its path under views/.
  def self.sources
    table = { "" => "" }
    table.delete("")
    collect("", table)
    table
  end

  def self.collect(dir, table)
    Dir.children("#{ROOT}/views#{dir}").sort.each do |entry|
      path = "#{dir}/#{entry}"
      if File.directory?("#{ROOT}/views#{path}")
        collect(path, table)
      else
        source = File.read("#{ROOT}/views#{path}")
        table[path.delete_prefix("/")] = source.gsub("␠", " ").gsub("␍", "\r")
      end
    end
    nil
  end

  # "subject/case" of every case, in the order of the snapshots.
  def self.cases(sources)
    names = Array.new(0) { "" }
    sources.each_key do |path|
      parts = path.split("/")
      next if parts.size != 2 || parts[0] == "layouts" || parts[1].start_with?("_")

      names << path.delete_suffix(".html.erb")
    end
    names.sort
  end

  def self.subject(name)
    name.split("/")[0].to_s
  end

  # The layout of a case, "" for none.
  def self.layout(name, sources)
    sources.key?("layouts/#{name}.html.erb") ? "layouts/#{name}" : ""
  end

  # A page as a snapshot has it: what a diff would hide is written out.
  def self.visible(html)
    text = html.end_with?("\n") ? html : "#{html}\n#{NO_NEWLINE}\n"
    text.gsub("\r", "␍").gsub(" \n", "␠\n")
  end

  # A page with what has no meaning in HTML taken out, which is how two pages
  # are compared: the order of a tag's attributes (they are sorted by name,
  # the white space between them staying where it is) and the slash at the
  # end of an element that has no closing tag (`<br />`). What is in a
  # comment, a script or a style is no tag and stays.
  def self.normalized(html)
    out = +""
    from = 0
    while from < html.size
      at = html.index("<", from)
      break if at.nil?

      out << html[from, at - from].to_s
      if html[at, 4] == "<!--"
        from = past(html, "-->", at)
        out << html[at, from - at].to_s
        next
      end
      tag = opening_tag(html[at, html.size - at].to_s)
      if tag.empty?
        out << "<"
        from = at + 1
      else
        out << sorted_tag(tag)
        from = at + tag.size
        raw = tag[/\A<(script|style)(?=[\s\/>])/i, 1].to_s
        unless raw.empty?
          ends = html.index(/<\/#{raw}/i, from) || html.size
          out << html[from, ends - from].to_s
          from = ends
        end
      end
    end
    out << html[from, html.size - from].to_s
    out
  end

  # Where html goes on after the next `mark`.
  def self.past(html, mark, from)
    at = html.index(mark, from)
    at.nil? ? html.size : at + mark.size
  end

  VOID = %w[area base br col embed hr img input link meta source track wbr]
  ATTRIBUTE = /\A(\s+)([^\s"'<>\/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)/

  # The opening tag that text starts with, "" for none.
  def self.opening_tag(text)
    text[/\A<[a-zA-Z][^\s\/>]*(?:\s+[^\s"'<>\/=]+(?:\s*=\s*(?:"[^"]*"|'[^']*'|[^\s"'=<>`]+))?)*\s*\/?>/].to_s
  end

  def self.sorted_tag(tag)
    name = tag[/\A<[^\s\/>]+/].to_s
    rest = tag[name.size, tag.size - name.size].to_s
    spaces = Array.new(0) { "" }
    attributes = Array.new(0) { "" }
    while (found = ATTRIBUTE.match(rest))
      spaces << found[1].to_s
      attributes << found[2].to_s
      size = found[0].to_s.size
      rest = rest[size, rest.size - size].to_s
    end
    rest = ">" if VOID.include?(name[1, name.size - 1].to_s) && rest.strip == "/>"
    out = +""
    out << name
    i = 0
    by_name(attributes).each do |attribute|
      out << spaces[i] << attribute
      i += 1
    end
    out << rest
    out
  end

  # Sorted by name; of one that is there twice a browser takes the first, so
  # those keep their order.
  def self.by_name(attributes)
    sorted = Array.new(0) { "" }
    attributes.each do |attribute|
      name = attribute_name(attribute)
      at = sorted.size
      at -= 1 while at > 0 && attribute_name(sorted[at - 1].to_s) > name
      sorted.insert(at, attribute)
    end
    sorted
  end

  def self.attribute_name(attribute)
    attribute[/\A[^\s=]+/].to_s
  end

  def self.snapshot_path(subject)
    "#{ROOT}/snapshots/#{subject}.expected"
  end

  # The line a case starts with in its subject's snapshot.
  def self.heading(name)
    "=== #{name}\n"
  end

  # What a snapshot holds, by "subject/case".
  def self.pages(path)
    pages = { "" => "" }
    pages.delete("")
    return pages unless File.exist?(path)

    name = ""
    body = +""
    File.read(path).each_line do |line|
      if line.start_with?("=== ")
        pages[name] = body unless name.empty?
        name = line.delete_prefix("=== ").chomp
        body = +""
      else
        body << line
      end
    end
    pages[name] = body unless name.empty?
    pages
  end
end
