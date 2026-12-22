#!/usr/bin/env ruby
# frozen_string_literal: true

require 'csv'
require 'json'
require 'yaml'
require 'date'
require 'time'
require 'fileutils'
require 'optparse'
require 'tmpdir'
require 'open3'

require_relative 'lib/track_parsers'
require_relative 'lib/track_processor'

# Consolidates raw GPX / FIT / TCX tracks (from Suunto fetch cache, RunGap/Suunto
# folders, or Strava Account Export ZIP archives) + _data/activities.csv into:
#   - _data/race_tracks.yml          (compact SSR metrics + splits)
#   - assets/data/races/<slug>.json  (simplified map geometry + 200pt profile)
#   - _data/races.json               (refreshed overview GeoJSON with post URLs)
class RaceTrackConsolidator
  DEFAULT_MANIFEST = '_data/race_manifest.yml'
  DEFAULT_CSV = '_data/activities.csv'
  DEFAULT_SUMMARY_OUT = '_data/race_tracks.yml'
  DEFAULT_TRACKS_DIR = 'assets/data/races'
  DEFAULT_RACES_JSON = '_data/races.json'
  DEFAULT_INPUT_DIR = 'tmp/race_tracks_raw'
  TRACK_EXTENSIONS = %w[.gpx .fit .tcx .gpx.gz .fit.gz .tcx.gz].freeze

  def initialize(
    manifest_path: DEFAULT_MANIFEST,
    csv_path: DEFAULT_CSV,
    summary_out: DEFAULT_SUMMARY_OUT,
    tracks_dir: DEFAULT_TRACKS_DIR,
    races_json_path: DEFAULT_RACES_JSON,
    inputs: [DEFAULT_INPUT_DIR],
    metrics_only: false
  )
    @manifest_path = manifest_path
    @csv_path = csv_path
    @summary_out = summary_out
    @tracks_dir = tracks_dir
    @races_json_path = races_json_path
    @inputs = Array(inputs).reject { |p| p.nil? || p.to_s.strip.empty? }
    @metrics_only = metrics_only
  end

  def run
    manifest = YAML.safe_load(File.read(@manifest_path)) || []
    csv_by_suunto_id, csv_by_strava_id = load_csv_index
    existing_races = load_existing_races

    Dir.mktmpdir('bds-race-import') do |tmpdir|
      file_index = @metrics_only ? empty_file_index : build_file_index(@inputs, tmpdir)

      summary_map = {}
      new_features_by_url = {}
      tracks_written = 0
      metrics_only_count = 0

      FileUtils.mkdir_p(@tracks_dir)

      manifest.each do |entry|
        slug = entry['slug']
        suunto_ids = Array(entry['suunto_ids']).compact
        strava_id = entry['strava_id']&.to_s

        csv_rows = suunto_ids.map { |sid| csv_by_suunto_id[sid] }.compact
        csv_rows = [csv_by_strava_id[strava_id]].compact if csv_rows.empty? && strava_id
        fallback_race = find_fallback_race(existing_races, entry)

        matched_files, source_label = resolve_track_files(entry, csv_rows, file_index)
        raw_segments = matched_files.flat_map do |path|
          parsed = RaceTracks::TrackParsers.parse_file(path)
          parsed.segments
        end

        result = RaceTracks::TrackProcessor.process(
          entry,
          raw_segments,
          csv_rows: csv_rows,
          fallback_race: fallback_race,
          source: source_label
        )

        summary_map[slug] = result[:summary_entry]
        new_features_by_url[entry['url']] = result[:geojson_feature]

        track_path = File.join(@tracks_dir, "#{slug}.json")
        if result[:track_json]
          File.write(track_path, JSON.generate(result[:track_json]))
          tracks_written += 1
        elsif File.exist?(track_path)
          # Preserve an existing consolidated track file if running without that raw source
          existing_track = JSON.parse(File.read(track_path))
          if existing_track['segments'] && !existing_track['segments'].empty?
            preserved = rebuild_from_existing_track(entry, existing_track, csv_rows, fallback_race)
            summary_map[slug] = preserved[:summary_entry]
            new_features_by_url[entry['url']] = preserved[:geojson_feature]
            tracks_written += 1
          else
            metrics_only_count += 1
          end
        else
          metrics_only_count += 1
        end
      end

      write_summary_yaml(summary_map)
      write_races_json(existing_races, manifest, new_features_by_url)

      puts "Consolidated #{manifest.size} races: #{tracks_written} with GPS tracks, #{metrics_only_count} metrics-only."
      puts "  Summary YAML: #{@summary_out}"
      puts "  Tracks dir:   #{@tracks_dir}/"
      puts "  Overview map: #{@races_json_path}"

      {
        total: manifest.size,
        tracks_written: tracks_written,
        metrics_only: metrics_only_count,
        summary: summary_map
      }
    end
  end

  private

  def load_csv_index
    by_suunto = {}
    by_strava = {}
    return [by_suunto, by_strava] unless @csv_path && File.exist?(@csv_path)

    CSV.foreach(@csv_path, headers: true) do |row|
      sid = row['source id'].to_s.strip
      next if sid.empty?

      case row['source'].to_s.strip
      when 'Suunto App' then by_suunto[sid] = row
      when 'Strava' then by_strava[sid] = row
      end
    end

    [by_suunto, by_strava]
  end

  def load_existing_races
    return [] unless @races_json_path && File.exist?(@races_json_path)

    parsed = JSON.parse(File.read(@races_json_path))
    Array(parsed['features'])
  rescue JSON::ParserError
    []
  end

  def find_fallback_race(existing_races, entry)
    race_date = entry['race_date'].to_s
    url = entry['url'].to_s

    exact_url = existing_races.find { |f| !url.empty? && f.dig('properties', 'URL') == url }
    return exact_url if exact_url

    candidates = existing_races.select { |feat| matches_existing_feature?(feat, entry) }
    return nil if candidates.empty?

    candidates.min_by do |feat|
      props = feat['properties'] || {}
      feat_date = props['Date'].to_s[0, 10]
      day_diff = (Date.parse(feat_date) - Date.parse(race_date)).abs rescue 99
      [day_diff, -title_similarity(entry['title'], props['Race name'])]
    end
  end

  def normalize_tokens(str)
    str.to_s
       .downcase
       .tr('éèêëàâäîïôöùûüç', 'eeeeaaaiioouuuc')
       .gsub(/[^a-z0-9]+/, ' ')
       .split
       .reject { |t| t.length < 2 }
  end

  def title_similarity(a, b)
    ta = normalize_tokens(a)
    tb = normalize_tokens(b)
    return 0.0 if ta.empty? || tb.empty?

    union = (ta | tb).length.to_f
    (ta & tb).length / union
  end

  def empty_file_index
    { by_basename: {}, by_strava_id: {}, all_files: [], metadata_cache: {} }
  end

  def build_file_index(inputs, tmpdir)
    index = empty_file_index

    inputs.each_with_index do |input_path, idx|
      next unless File.exist?(input_path)

      if File.file?(input_path) && input_path.downcase.end_with?('.zip')
        extract_dir = File.join(tmpdir, "zip_#{idx}")
        FileUtils.mkdir_p(extract_dir)
        extract_zip(input_path, extract_dir)
        scan_directory(extract_dir, index)
      elsif File.directory?(input_path)
        scan_directory(input_path, index)
      elsif track_file?(input_path)
        register_track_file(input_path, index)
      end
    end

    index
  end

  def extract_zip(zip_path, dest_dir)
    _out, err, status = Open3.capture3('unzip', '-q', '-o', zip_path, '-d', dest_dir)
    raise "Failed to unzip #{zip_path}: #{err}" unless status.success?
  end

  def scan_directory(dir, index)
    # Index Strava Account Export activities.csv if present
    Dir.glob(File.join(dir, '**', 'activities.csv')).each do |strava_csv|
      base_dir = File.dirname(strava_csv)
      index_strava_archive_csv(strava_csv, base_dir, index)
    end

    Dir.glob(File.join(dir, '**', '*')).sort.each do |path|
      next unless File.file?(path) && track_file?(path)

      register_track_file(path, index)
    end
  end

  def index_strava_archive_csv(csv_path, base_dir, index)
    CSV.foreach(csv_path, headers: true) do |row|
      aid = row['Activity ID'].to_s.strip
      filename = row['Filename'].to_s.strip
      next if aid.empty? || filename.empty?

      full_path = File.join(base_dir, filename)
      index[:by_strava_id][aid] = full_path if File.exist?(full_path)
    end
  rescue CSV::MalformedCSVError
    nil
  end

  def track_file?(path)
    lower = path.downcase
    TRACK_EXTENSIONS.any? { |ext| lower.end_with?(ext) }
  end

  def register_track_file(path, index)
    stem = strip_track_ext(File.basename(path)).downcase
    index[:by_basename][stem] ||= path
    index[:all_files] << path
  end

  def strip_track_ext(filename)
    filename.sub(/\.(gpx|fit|tcx)(\.gz)?\z/i, '')
  end

  def resolve_track_files(entry, csv_rows, index)
    suunto_ids = Array(entry['suunto_ids']).compact
    slug = entry['slug'].downcase
    strava_id = entry['strava_id']&.to_s

    # 1. Exact Suunto ID matches (supports multi-segment stitched races!)
    suunto_files = suunto_ids.map { |sid| index[:by_basename][sid.downcase] }.compact
    return [suunto_files, 'suunto'] if !suunto_ids.empty? && suunto_files.size == suunto_ids.size

    # 2. Exact slug match (manual <slug>.gpx / .fit override)
    if index[:by_basename][slug]
      return [[index[:by_basename][slug]], 'local']
    end

    # 3. Strava Account Archive CSV or <strava_id>.gpx/.fit match
    if strava_id
      strava_file = index[:by_strava_id][strava_id] || index[:by_basename][strava_id]
      return [[strava_file], 'strava_archive'] if strava_file
    end

    # 4. Partial Suunto matches if at least one segment was found
    return [suunto_files, 'suunto'] unless suunto_files.empty?

    # 5. Timestamp + distance fuzzy match against CSV UTC start time (RunGap bulk exports)
    unless csv_rows.empty? || index[:all_files].empty?
      fuzzy_files = csv_rows.map { |row| fuzzy_match_file(row, index) }.compact
      return [fuzzy_files, 'local'] unless fuzzy_files.empty?
    end

    [[], nil]
  end

  def fuzzy_match_file(csv_row, index)
    utc_str = csv_row['utc time'].to_s.strip
    return nil if utc_str.empty?

    target_time = Time.parse("#{utc_str} UTC").utc
    target_dist_m = csv_row['distance(m)'].to_f

    index[:all_files].find do |path|
      meta = track_metadata(path, index)
      next false unless meta && meta[:start_time]

      time_diff = (meta[:start_time] - target_time).abs
      next false if time_diff > 900 # 15 minutes tolerance

      if target_dist_m > 0 && meta[:distance_m] > 0
        ((meta[:distance_m] - target_dist_m).abs / target_dist_m) <= 0.15
      else
        true
      end
    end
  rescue ArgumentError
    nil
  end

  def track_metadata(path, index)
    return index[:metadata_cache][path] if index[:metadata_cache].key?(path)

    parsed = RaceTracks::TrackParsers.parse_file(path)
    pts = parsed.segments.flatten
    dist = 0.0
    pts.each_cons(2) { |a, b| dist += RaceTracks::TrackProcessor.haversine_m(a.lat, a.lon, b.lat, b.lon) }
    index[:metadata_cache][path] = { start_time: parsed.start_time, distance_m: dist }
  rescue StandardError
    index[:metadata_cache][path] = nil
  end

  def rebuild_from_existing_track(entry, existing_track, csv_rows, fallback_race)
    raw_segments = Array(existing_track['segments']).map do |seg|
      seg.map do |pt|
        RaceTracks::TrackPoint.new(lat: pt[0], lon: pt[1], ele: pt[2])
      end
    end

    # When preserving an already-consolidated JSON, reuse existing summary metrics + splits if present
    existing_summary = if File.exist?(@summary_out)
                         (YAML.safe_load(File.read(@summary_out)) || {})[entry['slug']]
                       end
    result = RaceTracks::TrackProcessor.process(entry, raw_segments, csv_rows: csv_rows, fallback_race: fallback_race, source: 'cached')
    if existing_summary && existing_summary['has_track']
      result[:summary_entry] = existing_summary
    end
    result
  end

  def write_summary_yaml(summary_map)
    FileUtils.mkdir_p(File.dirname(@summary_out))
    ordered = summary_map.sort.to_h
    File.write(@summary_out, ordered.to_yaml)
  end

  def write_races_json(existing_races, manifest, new_features_by_url)
    # Preserve historical non-post features (e.g. 2014 road races, Table Mountain, Clichy, Viva Las Vegas)
    preserved = existing_races.reject do |feat|
      manifest.any? { |entry| matches_existing_feature?(feat, entry) }
    end

    combined = preserved + new_features_by_url.values
    combined.sort_by! { |feat| feat.dig('properties', 'Date').to_s }.reverse!

    payload = {
      'type' => 'FeatureCollection',
      'features' => combined
    }

    FileUtils.mkdir_p(File.dirname(@races_json_path))
    File.write(@races_json_path, JSON.generate(payload))
  end

  def matches_existing_feature?(feat, entry)
    props = feat['properties'] || {}
    return true if props['URL'] == entry['url']

    feat_date = props['Date'].to_s[0, 10]
    race_date = entry['race_date'].to_s
    return false if feat_date.empty? || race_date.empty?

    day_diff = (Date.parse(feat_date) - Date.parse(race_date)).abs rescue 99
    return true if day_diff == 0

    day_diff == 1 && title_similarity(entry['title'], props['Race name']) >= 0.5
  end
end

if __FILE__ == $PROGRAM_NAME
  options = {
    manifest: RaceTrackConsolidator::DEFAULT_MANIFEST,
    csv: RaceTrackConsolidator::DEFAULT_CSV,
    summary_out: RaceTrackConsolidator::DEFAULT_SUMMARY_OUT,
    tracks_dir: RaceTrackConsolidator::DEFAULT_TRACKS_DIR,
    races_json: RaceTrackConsolidator::DEFAULT_RACES_JSON,
    inputs: [],
    metrics_only: false
  }

  OptionParser.new do |opts|
    opts.banner = "Usage: ruby #{$PROGRAM_NAME} [options]"
    opts.on('-i', '--input PATH', 'Input directory, track file, or Strava export ZIP (repeatable)') { |v| options[:inputs] << v }
    opts.on('-m', '--manifest PATH', 'Path to race_manifest.yml') { |v| options[:manifest] = v }
    opts.on('-c', '--csv PATH', 'Path to activities.csv') { |v| options[:csv] = v }
    opts.on('-s', '--summary PATH', 'Output path for race_tracks.yml') { |v| options[:summary_out] = v }
    opts.on('-t', '--tracks-dir DIR', 'Output directory for per-race JSON tracks') { |v| options[:tracks_dir] = v }
    opts.on('-r', '--races-json PATH', 'Path to races.json overview map') { |v| options[:races_json] = v }
    opts.on('--metrics-only', 'Generate metrics-only summary without reading raw GPS tracks') { options[:metrics_only] = true }
    opts.on('-h', '--help', 'Show help') do
      puts opts
      exit 0
    end
  end.parse!

  options[:inputs] << RaceTrackConsolidator::DEFAULT_INPUT_DIR if options[:inputs].empty?

  RaceTrackConsolidator.new(
    manifest_path: options[:manifest],
    csv_path: options[:csv],
    summary_out: options[:summary_out],
    tracks_dir: options[:tracks_dir],
    races_json_path: options[:races_json],
    inputs: options[:inputs],
    metrics_only: options[:metrics_only]
  ).run
end
