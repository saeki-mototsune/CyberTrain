# The rows test/rails_takeover.rb reads, written through Active Record: a
# save (which binds its values), insert_all and update_all (insert_all writes
# them into the statement as literals). The clock is frozen, so the
# timestamps are the same on every run.
require "active_support/testing/time_helpers"
include ActiveSupport::Testing::TimeHelpers

travel_to Time.utc(2026, 3, 1, 9, 0, 0)

Shop.create!(
  name: "Café 東京 🍣", code: "tokyo", nickname: "naïve", notes: "line one\nline 'two' \"quoted\"\n",
  balance: BigDecimal("-1234567.12345678"), fee: BigDecimal("1.005"),
  reserve: BigDecimal("12345678901234567890.0123456789"), ratio: BigDecimal("0.1"), rating: 4.5,
  visits: 9_007_199_254_740_993,
  settings: { "theme" => "<b>dark</b> & 夜", "limits" => { "max" => 3, "ratio" => 0.25 }, "tags" => ["a", nil, true] },
  extra: [1, "two", nil], active: true, verified: false,
  opened_on: Date.new(2020, 2, 29), opens_at: "09:30",
  last_sale_at: Time.utc(2026, 3, 1, 12, 34, 56, 789_012), archived_at: nil,
  badge: "\x00\x01\xFFPNG".b
)

travel_to Time.utc(2026, 3, 1, 9, 0, 0) + 0.25r, with_usec: true
# Whole numbers in decimal columns, a whole second, a date before 1970.
Shop.create!(
  name: "Whole", code: "whole", notes: "", balance: BigDecimal("250"), fee: BigDecimal("-3"),
  reserve: BigDecimal("1e19"), ratio: BigDecimal("7"), rating: 2.0,
  extra: "text", active: false, verified: true, opened_on: Date.new(1969, 7, 20),
  last_sale_at: Time.utc(2026, 3, 1, 12, 0, 0), archived_at: Time.utc(2026, 3, 2, 8, 0, 0)
)

# Nothing given: the columns' defaults and NULLs.
Shop.create!(name: "Nulls")

# insert_all, with a time in another zone, before 1970 and one microsecond long.
Shop.insert_all!([
  { name: "Bulk", code: "bulk", balance: BigDecimal("0.00000001"), fee: BigDecimal("99999999.99"),
    reserve: BigDecimal("-0.0000000001"), settings: { "bulk" => true }, extra: { "n" => nil }, active: false,
    verified: true, opened_on: Date.new(2026, 12, 31),
    last_sale_at: ActiveSupport::TimeZone["Asia/Tokyo"].local(2026, 3, 1, 21, 0, 0) + Rational(1, 1_000_000) },
  { name: "Old", code: "old", balance: BigDecimal("-0.1"), fee: BigDecimal("0"),
    reserve: nil, settings: {}, extra: nil, active: true, verified: nil, opened_on: nil,
    last_sale_at: Time.utc(1969, 12, 31, 23, 59, 59, 500_000) }
])

shop = Shop.find_by!(code: "whole")
Shop.where(id: shop.id).update_all(visits: 7)

post = Post.create!(shop: Shop.first, title: "Première")
Post.create!(shop: shop, title: "Second")
post.tags << Tag.create!(name: "news")
photo = Photo.create!(url: "a.png")
Comment.create!(body: "on the post", commentable: post, subject: photo)
Comment.create!(body: "on the photo", commentable: photo)
photo.comments.create!(body: "二つ目")
