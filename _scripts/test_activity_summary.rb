#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative '../_scripts/generate_activity_summary'
require 'yaml'
require 'tmpdir'

def assert(condition, message)
  raise message unless condition
end

puts 'Testing Activity Summary Generator...'

Dir.mktmpdir do |tmpdir|
  # 1. Test against the real activities CSV
  output_path = File.join(tmpdir, 'test_summary.yml')
  generator = ActivitySummaryGenerator.new('_data/activities.csv', output_path)
  summary = generator.generate

  assert(!summary.empty?, 'Summary should not be empty')
  assert(summary['total_activities'] > 0, 'Should have total_activities')
  assert(summary['total_distance_km'] > 0, 'Should have total_distance_km')
  assert(summary['total_elevation_gain_m'] > 0, 'Should have total_elevation_gain_m')
  assert(summary['yearly_stats'] && !summary['yearly_stats'].empty?, 'Should have yearly stats')
  assert(summary['activity_type_details'] && !summary['activity_type_details'].empty?, 'Should have activity type details')
  assert(summary['averages'], 'Should have averages')
  assert(summary['date_range'] && summary['date_range']['active_days'] > 0, 'Should have date_range with active_days')
  assert(summary['date_range']['active_days'] <= summary['date_range']['span_days'] + 1, 'active_days must not exceed span')
  assert(summary['streaks'] && summary['streaks']['current_days'] > 0, 'Should have current streak')
  assert(summary['streaks']['longest_days'] >= summary['streaks']['current_days'], 'longest streak >= current streak')
  assert(summary['monthly_trends'] && !summary['monthly_trends'].empty?, 'Should have monthly trends')
  assert(summary['personal_records'] && summary['personal_records']['Trail Running'], 'Should have Trail Running PRs')
  assert(summary['personal_records']['Trail Running']['longest_duration_hours'], 'Trail Running PRs should include duration')
  assert(summary['recent_summary'] && summary['recent_summary']['last_30_days'], 'Should have recent summary')
  assert(summary['totals'], 'Should have totals')
  assert(summary['daily_counts'] && !summary['daily_counts'].empty?, 'Should have daily counts')

  yaml_content = YAML.load_file(output_path)
  assert(yaml_content == summary, 'YAML output should match summary')
  puts "✓ Real CSV summary valid (#{summary['total_activities']} activities, #{summary['date_range']['active_days']} active days, streak: #{summary['streaks']['current_days']}d / record: #{summary['streaks']['longest_days']}d)"

  # 2. Synthetic unit test for streak & latest_date-anchored 30-day window
  fixture_csv = File.join(tmpdir, 'fixture.csv')
  fixture_out = File.join(tmpdir, 'fixture.yml')
  File.write(fixture_csv, <<~CSV)
    local time,activity,source activity,duration(s),distance(m),calories(kcal),avg heartrate,max heartrate,avg speed(m/s),min elevation(m),max elevation(m),elevationgain(m),elevationloss(m)
    2020-01-01 08:00:00,Running,running,1800,5000,300,150,170,2.78,10,50,40,40
    2020-01-02 08:00:00,Running,running,1800,6000,350,152,172,3.33,10,60,50,50
    2020-01-03 08:00:00,Trail Running,running,3600,10000,700,155,180,2.78,100,400,300,300
    2020-01-05 08:00:00,Cycling,cycling,3600,25000,600,140,165,6.94,20,120,100,100
    2020-01-06 08:00:00,Cycling,cycling,1800,12000,300,135,155,6.67,20,80,60,60
    2020-01-06 18:00:00,Walking,walking,1200,1500,90,100,115,1.25,20,30,10,10
  CSV

  fx = ActivitySummaryGenerator.new(fixture_csv, fixture_out).generate
  assert(fx['date_range']['active_days'] == 5, "Expected 5 active days, got #{fx['date_range']['active_days']}")
  assert(fx['streaks']['longest_days'] == 3, "Expected longest streak 3, got #{fx['streaks']['longest_days']}")
  assert(fx['streaks']['longest_start'] == '2020-01-01', 'Expected longest_start 2020-01-01')
  assert(fx['streaks']['longest_end'] == '2020-01-03', 'Expected longest_end 2020-01-03')
  assert(fx['streaks']['current_days'] == 2, "Expected current streak 2, got #{fx['streaks']['current_days']}")
  assert(fx['streaks']['current_start'] == '2020-01-05', 'Expected current_start 2020-01-05')
  assert(fx['streaks']['current_end'] == '2020-01-06', 'Expected current_end 2020-01-06')
  assert(fx['recent_summary']['last_30_days']['count'] == 6, 'Expected last_30_days anchored to latest_date (6 activities)')
  assert(fx['personal_records']['Trail Running']['longest_duration_hours'] == 1.0, 'Expected Trail Running duration PR')
  puts '✓ Synthetic streak, active_days, and anchored window tests passed'
end

puts "\nAll tests passed!"
