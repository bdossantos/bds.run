#!/usr/bin/env ruby
# frozen_string_literal: true

require 'json'
require 'yaml'
require 'zlib'
require 'tmpdir'
require 'fileutils'

require_relative 'lib/track_parsers'
require_relative 'lib/track_processor'
require_relative 'consolidate_race_tracks'

def assert(condition, message)
  raise message unless condition
end

def assert_in_delta(expected, actual, delta, message)
  raise "#{message} (expected #{expected} ± #{delta}, got #{actual.inspect})" unless actual && (expected - actual).abs <= delta
end

# Helper to build a minimal, spec-compliant binary FIT file with record messages.
def build_synthetic_fit(points)
  def_header = [
    0x40,       # Definition message, local type 0
    0x00,       # Reserved
    0x00,       # Little-endian
    20, 0x00,   # Global message number = 20 (record)
    5,          # 5 fields
    253, 4, 0x86, # timestamp (uint32)
    0,   4, 0x85, # position_lat (sint32)
    1,   4, 0x85, # position_long (sint32)
    78,  4, 0x86, # enhanced_altitude (uint32)
    3,   1, 0x02  # heart_rate (uint8)
  ].pack('C*')

  scale = 2_147_483_648.0 / 180.0
  records = points.map do |pt|
    ts = pt[:time].to_i - RaceTracks::FitParser::FIT_EPOCH_OFFSET
    lat = (pt[:lat] * scale).round
    lon = (pt[:lon] * scale).round
    alt = ((pt[:ele] + 500.0) * 5.0).round
    hr = pt[:hr] || 0xFF
    [0x00, ts, lat, lon, alt, hr].pack('CL<l<l<L<C')
  end.join

  data = def_header + records
  header = [14, 0x10, 2000, data.bytesize, '.FIT', 0].pack('CCS<L<a4S<')
  header + data + [0].pack('S<')
end

puts 'Testing Race Tracks Pipeline...'

Dir.mktmpdir do |tmpdir|
  # 1. Test GPX parser (including .gpx.gz decompression and HR extension)
  gpx_content = <<~XML
    <?xml version="1.0" encoding="UTF-8"?>
    <gpx version="1.1" xmlns="http://www.topografix.com/GPX/1/1" xmlns:gpxtpx="http://www.garmin.com/xmlschemas/TrackPointExtension/v1">
      <trk><trkseg>
        <trkpt lat="45.0000" lon="5.0000"><ele>500.0</ele><time>2023-06-01T08:00:00Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>150</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>
        <trkpt lat="45.0045" lon="5.0000"><ele>520.0</ele><time>2023-06-01T08:02:30Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>160</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>
        <trkpt lat="45.0090" lon="5.0000"><ele>540.0</ele><time>2023-06-01T08:05:00Z</time><extensions><gpxtpx:TrackPointExtension><gpxtpx:hr>165</gpxtpx:hr></gpxtpx:TrackPointExtension></extensions></trkpt>
      </trkseg></trk>
    </gpx>
  XML

  gpx_gz_path = File.join(tmpdir, 'sample.gpx.gz')
  Zlib::GzipWriter.open(gpx_gz_path) { |gz| gz.write(gpx_content) }
  parsed_gpx = RaceTracks::TrackParsers.parse_file(gpx_gz_path)
  assert(parsed_gpx.format == :gpx, 'Expected :gpx format')
  assert(parsed_gpx.segments.size == 1 && parsed_gpx.segments.first.size == 3, 'Expected 3 GPX points')
  assert(parsed_gpx.segments.first[1].hr == 160, 'Expected GPX HR 160')
  assert_in_delta(520.0, parsed_gpx.segments.first[1].ele, 0.01, 'Expected GPX ele 520')

  # 2. Test TCX parser
  tcx_path = File.join(tmpdir, 'sample.tcx')
  File.write(tcx_path, <<~XML)
    <?xml version="1.0" encoding="UTF-8"?>
    <TrainingCenterDatabase xmlns="http://www.garmin.com/xmlschemas/TrainingCenterDatabase/v2">
      <Activities><Activity Sport="Running"><Lap><Track>
        <Trackpoint><Time>2023-06-01T08:00:00Z</Time><Position><LatitudeDegrees>45.0</LatitudeDegrees><LongitudeDegrees>5.0</LongitudeDegrees></Position><AltitudeMeters>500</AltitudeMeters><HeartRateBpm><Value>152</Value></HeartRateBpm></Trackpoint>
        <Trackpoint><Time>2023-06-01T08:05:00Z</Time><Position><LatitudeDegrees>45.009</LatitudeDegrees><LongitudeDegrees>5.0</LongitudeDegrees></Position><AltitudeMeters>550</AltitudeMeters><HeartRateBpm><Value>168</Value></HeartRateBpm></Trackpoint>
      </Track></Lap></Activity></Activities>
    </TrainingCenterDatabase>
  XML
  parsed_tcx = RaceTracks::TrackParsers.parse_file(tcx_path)
  assert(parsed_tcx.format == :tcx, 'Expected :tcx format')
  assert(parsed_tcx.segments.first.size == 2, 'Expected 2 TCX points')
  assert(parsed_tcx.segments.first.last.hr == 168, 'Expected TCX HR 168')

  # 3. Test pure-Ruby binary FIT parser
  fit_path = File.join(tmpdir, 'sample.fit')
  t0 = Time.utc(2023, 6, 1, 8, 0, 0)
  fit_bytes = build_synthetic_fit([
    { time: t0,       lat: 45.0000, lon: 5.0000, ele: 500.0, hr: 145 },
    { time: t0 + 180, lat: 45.0050, lon: 5.0000, ele: 535.4, hr: 158 },
    { time: t0 + 360, lat: 45.0100, lon: 5.0000, ele: 570.0, hr: 170 }
  ])
  File.binwrite(fit_path, fit_bytes)
  parsed_fit = RaceTracks::TrackParsers.parse_file(fit_path)
  assert(parsed_fit.format == :fit, 'Expected :fit format')
  assert(parsed_fit.segments.first.size == 3, 'Expected 3 FIT points')
  assert_in_delta(45.005, parsed_fit.segments.first[1].lat, 0.0001, 'FIT latitude decode')
  assert_in_delta(535.4, parsed_fit.segments.first[1].ele, 0.3, 'FIT enhanced_altitude decode')
  assert(parsed_fit.segments.first[2].hr == 170, 'FIT heart rate decode')
  assert(parsed_fit.start_time == t0, 'FIT start_time decode')
  puts '✓ GPX (.gz), TCX, and binary FIT parsers passed'

  # 4. Test TrackProcessor: multi-segment stitching, Douglas-Peucker, splits, profile
  seg1 = (0..20).map do |i|
    RaceTracks::TrackPoint.new(
      lat: 45.0 + (i * 0.0009), lon: 5.0,
      ele: 200.0 + (i * 5.0),
      time: t0 + (i * 30),
      hr: 150 + (i % 10)
    )
  end
  # Segment 2 jumps 2 km away (simulating watch crash gap) -> gap must NOT inflate run distance!
  seg2 = (0..20).map do |i|
    RaceTracks::TrackPoint.new(
      lat: 45.05 + (i * 0.0009), lon: 5.0,
      ele: 300.0 + (i * 2.0),
      time: t0 + 1800 + (i * 30),
      hr: 160
    )
  end

  manifest_entry = {
    'slug' => '2023-06-01-test-race',
    'title' => 'Test Stitched Trail',
    'url' => '/2023/06/01/test-race.html',
    'race_date' => '2023-06-01',
    'note' => '2 segments'
  }
  processed = RaceTracks::TrackProcessor.process(manifest_entry, [seg1, seg2], source: 'suunto')
  summary = processed[:summary_entry]
  track = processed[:track_json]

  # Each segment is ~2.00 km -> stitched total should be ~4.00 km (NOT ~7.5 km with the crash jump!)
  assert_in_delta(4.0, summary['metrics']['distance_km'], 0.15, 'Multi-segment stitched distance excludes crash gap')
  assert(track['segments'].size == 2, 'Expected 2 distinct polylines for stitched race')
  assert(track['segments'].first.size < seg1.size, 'Expected Douglas-Peucker simplification on straight segment')
  assert(summary['split_distance_km'] == 1, 'Expected 1 km splits for <= 25 km race')
  assert(summary['splits'].size >= 3, "Expected >= 3 splits, got #{summary['splits'].size}")
  assert(summary['has_track'] && summary['has_elevation'] && summary['has_hr'], 'Expected track/ele/hr flags true')
  assert(track['profile'].size >= 10, 'Expected non-empty elevation profile')
  assert(processed[:geojson_feature]['properties']['URL'] == '/2023/06/01/test-race.html', 'Expected URL in GeoJSON')
  puts '✓ TrackProcessor (stitching, simplification, smoothing, splits, profile) passed'

  # 5. End-to-end consolidation test with historical race preservation + Strava archive matching
  raw_dir = File.join(tmpdir, 'raw')
  FileUtils.mkdir_p(raw_dir)
  FileUtils.cp(gpx_gz_path, File.join(raw_dir, 'abc123.gpx.gz'))

  manifest_file = File.join(tmpdir, 'manifest.yml')
  File.write(manifest_file, [
    {
      'slug' => '2023-06-01-test-race',
      'title' => 'Test Race',
      'post' => '_posts/2023/2023-06-01-test-race.md',
      'url' => '/2023/06/01/test-race.html',
      'race_date' => '2023-06-01',
      'suunto_ids' => ['abc123']
    }
  ].to_yaml)

  races_file = File.join(tmpdir, 'races.json')
  File.write(races_file, JSON.generate({
    'type' => 'FeatureCollection',
    'features' => [
      {
        'type' => 'Feature',
        'geometry' => { 'type' => 'Point', 'coordinates' => [2.29, 48.85] },
        'properties' => { 'Race name' => 'Historical 2014 Race', 'Date' => '2014-10-12 08:00:00 UTC', 'Distance (km)' => 20.15 }
      }
    ]
  }))

  summary_out = File.join(tmpdir, 'race_tracks.yml')
  tracks_out = File.join(tmpdir, 'tracks')

  consolidator = RaceTrackConsolidator.new(
    manifest_path: manifest_file,
    csv_path: nil,
    summary_out: summary_out,
    tracks_dir: tracks_out,
    races_json_path: races_file,
    inputs: [raw_dir]
  )
  stats = consolidator.run
  assert(stats[:tracks_written] == 1, 'Expected 1 track written')
  assert(File.exist?(File.join(tracks_out, '2023-06-01-test-race.json')), 'Expected track JSON file')

  updated_races = JSON.parse(File.read(races_file))['features']
  assert(updated_races.size == 2, 'Expected preserved historical race + newly consolidated race')
  assert(updated_races.any? { |f| f['properties']['Race name'] == 'Historical 2014 Race' }, 'Historical race preserved')
  assert(updated_races.any? { |f| f['properties']['URL'] == '/2023/06/01/test-race.html' }, 'New race URL written')
  puts '✓ End-to-end consolidation and historical races.json preservation passed'
end

# 6. Repository integrity checks
manifest = YAML.safe_load(File.read('_data/race_manifest.yml'))
race_tracks = YAML.safe_load(File.read('_data/race_tracks.yml'))
races_json = JSON.parse(File.read('_data/races.json'))

manifest_by_slug = manifest.each_with_object({}) { |e, h| h[e['slug']] = e }
assert(manifest.size == 29, "Expected 29 races in _data/race_manifest.yml, got #{manifest.size}")

manifest.each do |entry|
  slug = entry['slug']
  assert(File.exist?(entry['post']), "Manifest post not found: #{entry['post']}")
  assert(race_tracks.key?(slug), "Missing entry in _data/race_tracks.yml for #{slug}")

  track_meta = race_tracks[slug]
  assert(track_meta['default_layer'] == 'plan' || track_meta['default_layer'] == 'relief', "Invalid default_layer for #{slug}")
  if track_meta['has_track']
    json_path = track_meta['track_url'].sub(%r{\A/}, '')
    assert(File.exist?(json_path), "Missing track JSON referenced by #{slug}: #{json_path}")
    parsed = JSON.parse(File.read(json_path))
    assert(parsed['segments'].is_a?(Array) && !parsed['segments'].empty?, "Empty segments in #{json_path}")
    assert(parsed['profile'].is_a?(Array) && !parsed['profile'].empty?, "Empty profile in #{json_path}")
    assert(parsed['bounds'].is_a?(Array) && parsed['bounds'].size == 2, "Invalid bounds in #{json_path}")
  end
end

# Verify every race_activity include in _posts/ is valid and no strava_embed remains
include_count = 0
Dir.glob('_posts/**/*.md').sort.each do |post_path|
  content = File.read(post_path)
  assert(!content.include?('strava_embed'), "Leftover strava_embed found in #{post_path}")

  content.scan(/race_activity\.html\s+id=['"]([^'"]+)['"]/).each do |match|
    slug = match[0]
    include_count += 1
    assert(manifest_by_slug.key?(slug), "Unknown race_activity id '#{slug}' in #{post_path}")
    assert(race_tracks.key?(slug), "Missing race_tracks entry for '#{slug}' in #{post_path}")
  end
end
assert(include_count == 29, "Expected 29 race_activity includes across _posts/, got #{include_count}")

# Verify every URL in _data/races.json maps to an existing post in manifest
manifest_urls = manifest.map { |e| e['url'] }
races_json['features'].each do |feat|
  url = feat.dig('properties', 'URL')
  next if url.nil?

  assert(manifest_urls.include?(url), "Unknown post URL in _data/races.json: #{url}")
end

puts "✓ Repository integrity valid (#{manifest.size} manifest races, #{include_count} post includes, #{races_json['features'].size} overview map races)"
puts "\nAll race track tests passed!"
