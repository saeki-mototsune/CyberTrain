# usage: ruby spikes/compiled_views/seed.rb DATABASE ARTICLES COMMENTS
# Rows for the measured pages, into a database `blog migrate` made: ARTICLES
# articles with two comments each, the first with COMMENTS. Every tenth body
# holds characters that need escaping. Prints SQL to the sqlite3 module of
# python3, so that no gem is needed.
database, articles, comments = ARGV[0], ARGV[1].to_i, ARGV[2].to_i
at = "2026-12-01 09:00:00.000000"
sql = +"BEGIN;"
(1..articles).each do |i|
  body = i % 10 == 0 ? "#{i}. A <b>bold</b> claim & a \"quoted\" one." : "#{i}. Spinel compiles Ruby ahead of time into C."
  sql << "INSERT INTO articles (id, title, body, created_at, updated_at) VALUES (#{i}, 'Article #{i}', '#{body}', '#{at}', '#{at}');"
  (i == 1 ? comments : 2).times do |j|
    sql << "INSERT INTO comments (commenter, body, article_id, created_at, updated_at) VALUES ('Reader #{j}', 'Comment #{j} on article #{i}, it''s fine.', #{i}, '#{at}', '#{at}');"
  end
end
sql << "COMMIT;"
IO.popen(["python3", "-c", "import sqlite3, sys; sqlite3.connect(sys.argv[1]).executescript(sys.stdin.read())", database], "w") { |io| io << sql }
abort "seeding failed" unless $?.success?
