# frozen_string_literal: true

# The commits of main that the released site carries before the next release
# (script/site-build): a correction, or a part of the site that belongs to no
# version. Each is applied to the release's tree as one commit with the
# original's date, which the pages and the sitemap show. Only the pages'
# sources are taken from it (PATHS).

require "open3"

module SiteBuild
  module Backports
    FILE = "script/site-build.d/backports"
    PATHS = ["site", "docs/guide", "docs/api", ":(exclude)site/README.md", ":(exclude)docs/guide/README.md"].freeze

    module_function

    # The commits listed in the text: one per line, a comment after "#".
    def parse(text)
      text.lines.filter_map.with_index(1) do |line, number|
        commit = line.sub(/#.*/, "").strip
        next if commit.empty?
        raise "#{FILE}:#{number}: not a full commit id: #{commit}" unless commit.match?(/\A\h{40}\z/)

        commit
      end
    end

    # Applies them to tree, a worktree of root at tag; the lines to print.
    def apply(root:, tree:, tag:, list: File.read(File.join(root, FILE)))
      parse(list).map do |commit|
        _, status = git(root, "merge-base", "--is-ancestor", commit, "HEAD", check: false)
        raise "#{FILE}: #{commit} is not in this branch's history" unless status.success?

        _, status = git(root, "merge-base", "--is-ancestor", commit, tag, check: false)
        next "backport #{commit[0, 8]}: #{tag} has it already, its line can go" if status.success?

        diff, = git(root, "diff", "--binary", "#{commit}^1", commit, "--", *PATHS)
        raise "#{FILE}: #{commit} changes no page" if diff.empty?

        out, status = git(tree, "apply", "--3way", "--index", "-", input: diff, check: false)
        raise "#{FILE}: #{commit} does not apply to #{tag}:\n#{out}" unless status.success?

        date, = git(root, "log", "-1", "--format=%cI", commit)
        git(tree, "-c", "user.name=site-build", "-c", "user.email=site-build@localhost", "-c", "commit.gpgsign=false",
            "commit", "--no-verify", "-m", "Backport #{commit}", "--date", date.strip,
            env: { "GIT_COMMITTER_DATE" => date.strip })
        "backport #{commit[0, 8]}: applied to #{tag}"
      end
    end

    def git(dir, *args, input: "", env: {}, check: true)
      out, status = Open3.capture2e(env, "git", *args, chdir: dir, stdin_data: input, binmode: true)
      raise "git #{args.first} failed:\n#{out}" if check && !status.success?

      [out.force_encoding("UTF-8"), status]
    end
  end
end
