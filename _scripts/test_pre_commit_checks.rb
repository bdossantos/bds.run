#!/usr/bin/env ruby
# frozen_string_literal: true

require 'fileutils'
require 'tmpdir'
require_relative 'pre_commit_checks'

def assert(condition, message)
  raise message unless condition
end

puts 'Testing Pre-commit Checks Helper...'

Dir.mktmpdir do |tmpdir|
  # 1. frozen_string_literal checks
  ok_plain = File.join(tmpdir, 'ok_plain.rb')
  File.write(ok_plain, "# frozen_string_literal: true\n\nputs 'hi'\n")
  assert(PreCommitChecks.check_frozen_string_literal([ok_plain]).empty?, 'Plain frozen pragma should pass')

  ok_shebang = File.join(tmpdir, 'ok_shebang.rb')
  File.write(ok_shebang, "#!/usr/bin/env ruby\n# frozen_string_literal: true\n\nputs 'hi'\n")
  assert(PreCommitChecks.check_frozen_string_literal([ok_shebang]).empty?, 'Shebang + frozen pragma should pass')

  bad_missing = File.join(tmpdir, 'bad_missing.rb')
  File.write(bad_missing, "puts 'missing pragma'\n")
  missing_errs = PreCommitChecks.check_frozen_string_literal([bad_missing])
  assert(missing_errs.size == 1, 'Missing frozen pragma should fail')

  bad_late = File.join(tmpdir, 'bad_late.rb')
  File.write(bad_late, "#!/usr/bin/env ruby\n# comment\n# frozen_string_literal: true\n")
  late_errs = PreCommitChecks.check_frozen_string_literal([bad_late])
  assert(late_errs.size == 1, 'Pragma past line 2 should fail')
  puts '✓ frozen_string_literal unit tests passed'

  # 2. Jekyll YAML front matter checks
  posts_dir = File.join(tmpdir, '_posts')
  FileUtils.mkdir_p(posts_dir)

  valid_post = File.join(posts_dir, '2026-01-01-valid.md')
  File.write(valid_post, "---\ntitle: Hello\ndate: 2026-01-01\ntags: [trail, run]\n---\nBody\n")
  assert(PreCommitChecks.check_front_matter([valid_post]).empty?, 'Valid post front matter should pass')

  no_fm_page = File.join(tmpdir, 'README.md')
  File.write(no_fm_page, "# Regular markdown\n")
  assert(PreCommitChecks.check_front_matter([no_fm_page]).empty?, 'Non-post markdown without front matter should pass')

  empty_fm_page = File.join(tmpdir, 'empty_fm.md')
  File.write(empty_fm_page, "---\n---\nLiquid body\n")
  assert(PreCommitChecks.check_front_matter([empty_fm_page]).empty?, 'Empty front matter on non-post page should pass')

  missing_post_fm = File.join(posts_dir, '2026-01-02-missing.md')
  File.write(missing_post_fm, "# No front matter\n")
  assert(PreCommitChecks.check_front_matter([missing_post_fm]).size == 1, 'Post without front matter should fail')

  empty_post_fm = File.join(posts_dir, '2026-01-03-empty.md')
  File.write(empty_post_fm, "---\n---\nBody\n")
  assert(PreCommitChecks.check_front_matter([empty_post_fm]).size == 1, 'Post with empty front matter should fail')

  unclosed_fm = File.join(posts_dir, '2026-01-04-unclosed.md')
  File.write(unclosed_fm, "---\ntitle: Unclosed\nBody\n")
  assert(PreCommitChecks.check_front_matter([unclosed_fm]).size == 1, 'Unclosed front matter should fail')

  invalid_yaml = File.join(posts_dir, '2026-01-05-invalid.md')
  File.write(invalid_yaml, "---\ntitle: [unterminated\n---\nBody\n")
  assert(PreCommitChecks.check_front_matter([invalid_yaml]).size == 1, 'Invalid YAML front matter should fail')

  scalar_fm = File.join(tmpdir, 'scalar.md')
  File.write(scalar_fm, "---\njust a string\n---\nBody\n")
  assert(PreCommitChecks.check_front_matter([scalar_fm]).size == 1, 'Non-mapping front matter should fail')
  puts '✓ Jekyll front matter unit tests passed'
end

# 3. Validate all tracked repository Ruby files and Markdown/HTML files
ruby_files = (Dir.glob('_scripts/**/*.rb') + %w[Gemfile Rakefile]).select { |f| File.exist?(f) }.sort
ruby_errors = PreCommitChecks.check_frozen_string_literal(ruby_files)
assert(ruby_errors.empty?, "Repository frozen_string_literal errors:\n#{ruby_errors.join("\n")}")

content_files = Dir.glob('{*.md,_posts/**/*.md,_layouts/*.html,_includes/*.html}').sort
fm_errors = PreCommitChecks.check_front_matter(content_files)
assert(fm_errors.empty?, "Repository front matter errors:\n#{fm_errors.join("\n")}")
puts "✓ Repository validation passed (#{ruby_files.size} Ruby files, #{content_files.size} Markdown/HTML files)"

puts "\nAll pre-commit helper tests passed!"
