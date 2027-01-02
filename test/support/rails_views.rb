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
