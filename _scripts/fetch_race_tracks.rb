#!/usr/bin/env ruby
# frozen_string_literal: true

require 'yaml'
require 'net/http'
require 'uri'
require 'fileutils'
require 'optparse'

# One-shot downloader for raw Suunto / Sports Tracker GPX (with FIT fallback) files
# using the Suunto workout IDs declared in _data/race_manifest.yml.
class SuuntoTrackFetcher
  BASE_URL = 'https://api.sports-tracker.com/apiserver/v1/workout'
  DEFAULT_MANIFEST = '_data/race_manifest.yml'
  DEFAULT_OUTPUT_DIR = 'tmp/race_tracks_raw'
  REQUEST_DELAY_S = 0.3

  def initialize(session_key:, manifest_path: DEFAULT_MANIFEST, output_dir: DEFAULT_OUTPUT_DIR, force: false, slug_filter: nil)
    @session_key = session_key.to_s.strip
    @manifest_path = manifest_path
    @output_dir = output_dir
    @force = force
    @slug_filter = slug_filter
  end

  def run
    validate_session_key!
    entries = load_manifest
    FileUtils.mkdir_p(@output_dir)

    fetched = 0
    skipped = 0
    failed = []

    entries.each do |entry|
      suunto_ids = Array(entry['suunto_ids']).compact
      if suunto_ids.empty?
        puts "Skipping #{entry['slug']} (no suunto_ids in manifest)"
        next
      end

      suunto_ids.each do |sid|
        if !@force && already_downloaded?(sid)
          skipped += 1
          puts "  [cached] #{entry['slug']} (#{sid})"
          next
        end

        result = fetch_workout(sid)
        if result
          path = File.join(@output_dir, "#{sid}.#{result[:ext]}")
          File.binwrite(path, result[:body])
          fetched += 1
          puts "  [ok]     #{entry['slug']} (#{sid}) -> #{path} (#{(result[:body].bytesize / 1024.0).round(1)} KB)"
        else
          failed << "#{entry['slug']} (#{sid})"
          warn "  [FAIL]   #{entry['slug']} (#{sid})"
        end

        sleep(REQUEST_DELAY_S)
      end
    end

    puts "\nFetch complete: #{fetched} downloaded, #{skipped} cached, #{failed.size} failed."
    unless failed.empty?
      warn 'Failed workouts:'
      failed.each { |item| warn "  - #{item}" }
      warn "\nTip: You can also export these files manually from Suunto App / RunGap / Strava archive"
      warn 'and pass them to: bundle exec rake consolidate_race_tracks[path/to/files]'
      exit 1
    end
  end

  private

  def validate_session_key!
    return unless @session_key.empty?

    warn <<~MSG
      Error: SUUNTO_SESSION_KEY environment variable is required.

      How to get it (takes ~15 seconds):
        1. Log in to https://www.sports-tracker.com with your Suunto App account
        2. Open DevTools -> Application -> Cookies -> copy the `sessionkey` value
           (or run in browser console: document.cookie.match(/sessionkey=([^;]+)/)[1])
        3. Run:
           SUUNTO_SESSION_KEY="your_sessionkey" bundle exec rake fetch_race_tracks

      Alternative (zero tokens): export GPX/FIT files from RunGap, Suunto App, or your
      Strava Account Archive ZIP, then run:
           bundle exec rake consolidate_race_tracks[/path/to/export_or_zip]
    MSG
    exit 1
  end

  def load_manifest
    entries = YAML.safe_load(File.read(@manifest_path)) || []
    return entries unless @slug_filter

    filtered = entries.select { |e| e['slug'] == @slug_filter }
    raise "Slug '#{@slug_filter}' not found in #{@manifest_path}" if filtered.empty?

    filtered
  end

  def already_downloaded?(sid)
    %w[gpx fit tcx gpx.gz fit.gz].any? { |ext| File.exist?(File.join(@output_dir, "#{sid}.#{ext}")) }
  end

  def fetch_workout(sid)
    # Try GPX first (clean XML with lat/lon/ele/time/HR), then fall back to binary FIT.
    [
      { endpoint: 'exportGpx', ext: 'gpx', validator: method(:valid_gpx?) },
      { endpoint: 'exportFit', ext: 'fit', validator: method(:valid_fit?) }
    ].each do |attempt|
      uri = URI("#{BASE_URL}/#{attempt[:endpoint]}/#{sid}?token=#{URI.encode_www_form_component(@session_key)}")
      res = http_get(uri)
      next unless res.is_a?(Net::HTTPSuccess) && attempt[:validator].call(res.body)

      return { ext: attempt[:ext], body: res.body }
    end

    nil
  end

  def http_get(uri, limit = 3)
    raise 'Too many HTTP redirects' if limit <= 0

    req = Net::HTTP::Get.new(uri)
    req['STTAuthorization'] = @session_key
    req['Cookie'] = "sessionkey=#{@session_key}"
    req['Accept'] = 'application/gpx+xml, application/octet-stream, */*'
    req['User-Agent'] = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)'

    res = Net::HTTP.start(uri.hostname, uri.port, use_ssl: true, open_timeout: 15, read_timeout: 30) do |http|
      http.request(req)
    end

    if res.is_a?(Net::HTTPRedirection) && res['location']
      return http_get(URI(res['location']), limit - 1)
    end

    if res.code == '401' || res.code == '403'
      warn "  HTTP #{res.code} Unauthorized for #{uri.path} — your SUUNTO_SESSION_KEY may have expired."
    end

    res
  rescue StandardError => e
    warn "  Network error fetching #{uri.path}: #{e.message}"
    nil
  end

  def valid_gpx?(body)
    return false if body.nil? || body.bytesize < 100

    head = body.byteslice(0, 2048).to_s.downcase
    head.include?('<gpx') && (body.include?('<trkpt') || body.include?('<rtept'))
  end

  def valid_fit?(body)
    !body.nil? && body.bytesize >= 14 && body.byteslice(8, 4) == '.FIT'
  end
end

if __FILE__ == $PROGRAM_NAME
  options = {
    manifest: SuuntoTrackFetcher::DEFAULT_MANIFEST,
    output: SuuntoTrackFetcher::DEFAULT_OUTPUT_DIR,
    force: false,
    slug: nil
  }

  OptionParser.new do |opts|
    opts.banner = "Usage: ruby #{$PROGRAM_NAME} [options]"
    opts.on('-m', '--manifest PATH', 'Path to race_manifest.yml') { |v| options[:manifest] = v }
    opts.on('-o', '--output DIR', 'Directory to cache raw track files') { |v| options[:output] = v }
    opts.on('-s', '--slug SLUG', 'Fetch only a single race slug') { |v| options[:slug] = v }
    opts.on('-f', '--force', 'Re-download already cached files') { options[:force] = true }
    opts.on('-h', '--help', 'Show help') do
      puts opts
      exit 0
    end
  end.parse!

  SuuntoTrackFetcher.new(
    session_key: ENV['SUUNTO_SESSION_KEY'],
    manifest_path: options[:manifest],
    output_dir: options[:output],
    force: options[:force],
    slug_filter: options[:slug]
  ).run
end
