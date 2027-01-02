require "cybertrain/core_ext"

# The answers of Active Support 8.1 about times and dates in a zone with
# summer time (docs/design.md D287); script/compare-core-ext runs this file
# too. A time is printed as its UTC instant: that is what both have alike.

def utc(time) = time.to_time.getutc.strftime("%F %T.%3N")

def say(label, value) = puts("#{label}: #{value.inspect}")

def span(range) = [utc(range.begin), utc(range.end)]

def days(range) = [range.begin.to_s, range.end.to_s]

Cybertrain::Clock.zone = Time.find_zone!("America/New_York")
Cybertrain::Clock.travel_to(Time.utc(2026, 3, 9, 2, 30))

at = Time.zone.local(2026, 3, 31, 9, 41, 27)
say("local", utc(at))
say("parse", ["2026-03-31 09:41:27", "2026-03-31", "2026-03-31T09:41:27Z", "2026-03-31 09:41:27 +0900", "2026-07-01 08:00"]
               .map { |text| utc(Time.zone.parse(text)) })
say("parse nothing", Time.zone.parse(""))
say("iso8601", utc(Time.zone.iso8601("2026-03-31T09:41:27+02:00")))
say("zone", [utc(Time.zone.now), Time.zone.today.to_s, Time.zone.yesterday.to_s, Time.zone.tomorrow.to_s, utc(Time.zone.at(0))])
say("Date", [Date.current.to_s, Date.yesterday.to_s, Date.tomorrow.to_s])

say("months and years", [at + 1.month, at - 1.month, at + 1.year, at + 11.months, at - 2.years, at + 3.months - 1.month].map { |t| utc(t) })
say("spans from now", [1.month.ago, 1.month.from_now, 2.years.ago, 6.months.since(at), 1.month.before(at), 1.year.after(at),
                       1.month.until(at)].map { |t| utc(t) })
say("spans as seconds", [1.month.to_i, 1.year.to_i, 18.months.to_i, (1.year + 1.month).to_i, 1.month.to_s])
say("spans compared", [1.month > 20.days, 1.month == 1.month, 12.months == 1.year, 1.year < 1.month, [2.months, 1.month].min == 1.month])
say("spans shown", [1.month.inspect, 3.months.inspect, 1.year.inspect, 2.years.inspect, (1.year + 2.months).inspect, -1.month.to_i])
say("spans counted", [(1.month * 3).to_i, (2.years - 1.month).to_i])
say("seconds from a time", [10.minutes.since(at), 1.hour.before(at), 1.fortnight.after(at), at.since(90), at.ago(90)].map { |t| utc(t) })
say("lengths", [90.seconds.in_minutes, 90.minutes.in_hours, 36.hours.in_days, 2.weeks.in_weeks, 2.hours.in_milliseconds])

moments = [at, Time.zone.local(2026, 3, 8, 12), Time.zone.local(2026, 11, 1, 0, 30), Time.zone.local(2024, 2, 29, 23, 59, 59),
           Time.zone.local(2026, 12, 31, 23)]
moments.each do |t|
  label = utc(t)
  say("#{label} starts", [t.beginning_of_hour, t.beginning_of_minute, t.beginning_of_day, t.midnight, t.noon, t.beginning_of_week,
                          t.beginning_of_month, t.beginning_of_quarter, t.beginning_of_year, t.at_beginning_of_month].map { |x| utc(x) })
  say("#{label} ends", [t.end_of_hour, t.end_of_minute, t.end_of_day, t.end_of_week, t.end_of_month, t.end_of_quarter, t.end_of_year,
                        t.at_end_of_quarter].map { |x| utc(x) })
  say("#{label} all", [t.all_day, t.all_week, t.all_month, t.all_quarter, t.all_year].map { |range| span(range) })
  say("#{label} moved", [t.days_ago(2), t.days_since(1), t.weeks_ago(1), t.weeks_since(1), t.next_day, t.prev_day, t.next_month,
                         t.prev_month, t.last_month, t.next_year, t.prev_year, t.last_year, t.months_ago(1)].map { |x| utc(x) })
  say("#{label} weeks", [t.next_week, t.next_week(:friday), t.prev_week, t.last_week(:sunday)].map { |x| utc(x) })
  say("#{label} days", [t.next_occurring(:monday), t.prev_occurring(:monday), t.next_occurring(:sunday), t.prev_occurring(:sunday)]
                         .map { |x| utc(x) })
  say("#{label} changed", [t.change(hour: 9), t.change(min: 5), t.change(day: 1, hour: 0), t.change(year: 2025, month: 1, day: 2),
                           t.change(sec: 3)].map { |x| utc(x) })
  say("#{label} asked", [t.past?, t.future?, t.today?, t.before?(at), t.after?(at), t.seconds_since_midnight])
end
say("today", [Time.zone.now.today?, Time.zone.now.yesterday?, 1.day.ago.yesterday?, 1.day.from_now.tomorrow?, 2.hours.from_now.today?])

dates = [Date.new(2026, 3, 31), Date.new(2024, 2, 29), Date.new(2026, 3, 8), Date.new(2026, 3, 9), Date.new(2025, 12, 31)]
dates.each do |d|
  label = d.to_s
  say("#{label} starts", [d.beginning_of_week, d.beginning_of_month, d.beginning_of_quarter, d.beginning_of_year].map { |x| x.to_s })
  say("#{label} ends", [d.end_of_week, d.end_of_month, d.end_of_quarter, d.end_of_year, d.at_end_of_month].map { |x| x.to_s })
  say("#{label} all", [d.all_week, d.all_month, d.all_quarter, d.all_year].map { |range| days(range) })
  say("#{label} moved", [d.yesterday, d.tomorrow, d.days_ago(3), d.days_since(3), d.weeks_ago(1), d.weeks_since(1), d.months_ago(1),
                         d.months_since(1), d.years_ago(1), d.years_since(1), d.last_month, d.last_year].map { |x| x.to_s })
  say("#{label} weeks", [d.next_week, d.next_week(:friday), d.prev_week, d.last_week(:sunday), d.next_occurring(:monday),
                         d.prev_occurring(:monday), d.next_occurring(:sunday), d.prev_occurring(:sunday)].map { |x| x.to_s })
  say("#{label} spans", [d + 1.month, d - 1.month, d + 1.year, d + 1.day, d - 1.week, d + 3, d + 1.month + 1.day].map { |x| x.to_s })
  say("#{label} changed", [d.change(day: 1), d.change(year: 2028, month: 1), d.advance(months: 1, days: 1), d.advance(years: -1)].map { |x| x.to_s })
  say("#{label} asked", [d.past?, d.future?, d.today?, d.yesterday?, d.tomorrow?, d.before?(Date.new(2026, 1, 1)), d.after?(Date.new(2026, 1, 1))])
end
# As times: Rails reads these in the zone only through in_time_zone.
say("a day in the zone", dates.map { |d| utc(d.in_time_zone.beginning_of_day) })
