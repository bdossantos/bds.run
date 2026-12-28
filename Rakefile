# frozen_string_literal: true

require 'fileutils'
require 'html-proofer'

BUILD_DIR = '_build'
NPM = ENV.fetch('NPM', 'npm')
NODE = ENV.fetch('NODE', 'node')
JAMPACK = './node_modules/.bin/jampack'
JEKYLL_ENV = ENV['JEKYLL_ENV'] || 'development'

module BuildHelpers
  def run_command(command, **kwargs)
    system(*command, **kwargs) || raise("Command failed: #{command.join(' ')}")
  end

  def jekyll_config_files
    files = ['_config.yml']
    production_config = "_config_#{JEKYLL_ENV}.yml"
    files << production_config if File.exist?(production_config)
    files
  end
end

include BuildHelpers

desc 'Jekyll build'
task :jekyll_build do
  puts '--> Jekyll build'
  FileUtils.rm_rf(BUILD_DIR)

  run_command(['jekyll', 'build', '-d', BUILD_DIR, '--config', jekyll_config_files.join(',')])

  if JEKYLL_ENV == 'production'
    puts '--> Run jampack'
    run_command([JAMPACK, BUILD_DIR])
  end
end

desc 'npm install'
task :npm_install do
  if ENV['CI'] == 'true' && Dir.exist?('node_modules')
    puts '--> Skipping npm install (installed via npm ci in CI)'
  else
    puts '--> Grab front-end packages with npm'
    run_command([NPM, 'install'])
  end
end

desc 'Minify all html'
task :minify_html do
  puts '--> Minifying html'
  run_command([
    './node_modules/.bin/html-minifier',
    '--input-dir', BUILD_DIR,
    '--output-dir', BUILD_DIR,
    '--file-ext', 'html',
    '--collapse-whitespace',
    '--conservative-collapse',
    '--remove-comments',
    '--remove-redundant-attributes',
    '--remove-default-type-attributes',
    '--use-short-doctype',
    '--minify-css',
    '--minify-js',
    '--minify-json'
  ])
end

desc 'Test for 404s and missing assets'
task :check_html do
  puts '--> Check for broken links'
  HTMLProofer.check_directory(
    BUILD_DIR,
    {
      ext: '.html',
      parallel: { in_processes: 4 },
      url_ignore: ['#', '/twitter.com/', '/disqus.com/'],
      validate_html: false,
      disable_external: true
    }
  ).run

  puts '--> Check stylesheet order'
  bad_order = Dir.glob("#{BUILD_DIR}/**/*.html").select do |path|
    html = File.read(path)
    sheets = html.scan(/<link\b[^>]*>/i).map do |tag|
      next unless tag.match?(/\brel=["']?stylesheet\b/i)

      tag[%r{\bhref=["']?(/assets/css/[^"'\s>]+)}i, 1]
    end.compact
    pico_idx = sheets.index('/assets/css/pico.min.css')
    custom_idx = sheets.index('/assets/css/custom.css')
    pico_idx && custom_idx && pico_idx > custom_idx
  end
  raise "Reversed stylesheet order in: #{bad_order.join(', ')}" unless bad_order.empty?
end

desc 'Fix files permissions'
task :fix_files_permissions do
  puts '--> Fix files permissions'
  Dir.glob("#{BUILD_DIR}/**/*").each do |path|
    File.chmod(File.directory?(path) ? 0o755 : 0o644, path)
  end
end

desc 'Run Ruby script tests and JS syntax checks'
task :test do
  puts '--> Running Ruby tests'
  run_command(['ruby', '_scripts/test_activity_summary.rb'])
  run_command(['ruby', '_scripts/test_race_tracks.rb'])
  run_command(['ruby', '_scripts/test_pre_commit_checks.rb'])

  puts '--> Checking JS syntax'
  Dir.glob('assets/js/*.js').sort.each do |js_file|
    run_command([NODE, '--check', js_file])
  end
end

desc 'Full build task'
task :build do
  puts '--> Start build'
  %i[npm_install jekyll_build minify_html fix_files_permissions check_html].each do |task_name|
    Rake::Task[task_name].invoke
  end
  puts '--> End'
end

task default: :build

desc 'Generate activity summary from CSV data'
task :generate_activity_summary do
  puts '--> Generating activity summary'
  run_command(['ruby', '_scripts/generate_activity_summary.rb'])
end

desc 'Fetch raw race GPX/FIT tracks from Suunto / Sports Tracker (requires SUUNTO_SESSION_KEY)'
task :fetch_race_tracks do
  puts '--> Fetching raw race tracks from Suunto / Sports Tracker'
  run_command(['ruby', '_scripts/fetch_race_tracks.rb'])
end

desc 'Consolidate race tracks and metrics into _data/race_tracks.yml, assets/data/races/, and _data/races.json'
task :consolidate_race_tracks, [:input] do |_t, args|
  puts '--> Consolidating race tracks'
  cmd = ['ruby', '_scripts/consolidate_race_tracks.rb']
  cmd += ['--input', args[:input]] if args[:input] && !args[:input].empty?
  run_command(cmd)
end
