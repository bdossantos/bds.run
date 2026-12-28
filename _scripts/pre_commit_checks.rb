#!/usr/bin/env ruby
# frozen_string_literal: true

require 'date'
require 'yaml'

module PreCommitChecks
  FROZEN_PRAGMA = '# frozen_string_literal: true'
  FRONT_MATTER_OPEN = /\A---\r?\n/.freeze
  FRONT_MATTER_CLOSE = /\A(?:---|\.\.\.)\r?\n?\z/.freeze

  module_function

  def safe_load_yaml(text)
    params = YAML.method(:safe_load).parameters
    kwargs = {}
    kwargs[:permitted_classes] = [Date, Time] if params.any? { |type, name| type == :key && name == :permitted_classes }
    kwargs[:aliases] = true if params.any? { |type, name| type == :key && name == :aliases }

    if kwargs.empty?
      YAML.safe_load(text, [Date, Time], [], true)
    else
      YAML.safe_load(text, **kwargs)
    end
  end

  def check_frozen_string_literal(paths)
    errors = []
    paths.each do |path|
      first_two = File.foreach(path).first(2).map(&:strip)
      unless first_two.include?(FROZEN_PRAGMA)
        errors << "#{path}: missing '#{FROZEN_PRAGMA}' in first 2 lines"
      end
    end
    errors
  end

  def check_front_matter(paths)
    errors = []
    paths.each do |path|
      content = File.read(path, encoding: 'UTF-8').sub(/\A\uFEFF/, '')
      is_post = path.start_with?('_posts/') || path.include?('/_posts/')

      unless content.match?(FRONT_MATTER_OPEN)
        errors << "#{path}: post is missing YAML front matter" if is_post
        next
      end

      lines = content.lines
      closing_idx = lines[1..].index { |line| line.match?(FRONT_MATTER_CLOSE) }
      if closing_idx.nil?
        errors << "#{path}: unclosed YAML front matter delimiter"
        next
      end

      yaml_body = lines[1, closing_idx].join
      if yaml_body.strip.empty?
        errors << "#{path}: post front matter must not be empty" if is_post
        next
      end

      begin
        parsed = safe_load_yaml(yaml_body)
        if is_post && (!parsed.is_a?(Hash) || parsed.empty?)
          errors << "#{path}: post front matter must be a non-empty YAML mapping"
        elsif !parsed.nil? && !parsed.is_a?(Hash)
          errors << "#{path}: front matter must be a YAML mapping"
        end
      rescue Psych::SyntaxError, Psych::DisallowedClass => e
        errors << "#{path}: invalid YAML front matter (#{e.message})"
      end
    end
    errors
  end
end

if __FILE__ == $PROGRAM_NAME
  command = ARGV.shift
  errors = case command
           when 'frozen-string-literal'
             PreCommitChecks.check_frozen_string_literal(ARGV)
           when 'front-matter'
             PreCommitChecks.check_front_matter(ARGV)
           else
             warn "Usage: #{$PROGRAM_NAME} <frozen-string-literal|front-matter> <files...>"
             exit 2
           end

  unless errors.empty?
    errors.each { |err| warn err }
    exit 1
  end
end
