require 'yaml'
require 'uri'
errors = []
Dir['*.md', 'docs/**/*.md'].each do |file|
  File.read(file, encoding: 'UTF-8').scan(/\]\(([^\s)]+)\)/).flatten.each do |link|
    next if link.match?(%r{^(https?://|mailto:)})
    path, fragment = link.split('#', 2)
    target = path.empty? ? file : File.expand_path(URI::DEFAULT_PARSER.unescape(path), File.dirname(file))
    unless File.exist?(target)
      errors << "#{file}: missing #{link}"
      next
    end
    next unless fragment && target.end_with?('.md')
    headings = File.readlines(target, encoding: 'UTF-8').grep(/^#+ /).map { |h| h.downcase.sub(/^#+ /,'').strip.gsub(/[^\p{L}\d _-]/,'').tr(' ','-') }
    errors << "#{file}: missing heading #{link}" unless headings.include?(fragment)
  end
end
Dir['.github/ISSUE_TEMPLATE/*.yml'].each do |file|
  form = YAML.safe_load(File.read(file, encoding: 'UTF-8'))
  next if File.basename(file) == 'config.yml'
  ids = []
  %w[name description body].each { |key| form.fetch(key) }
  form['body'].each do |field|
    type = field.fetch('type')
    attrs = field.fetch('attributes')
    next if type == 'markdown' && attrs['value']
    errors << file unless %w[input textarea dropdown checkboxes].include?(type) && attrs['label']
    ids << field.fetch('id')
    errors << file if %w[dropdown checkboxes].include?(type) && Array(attrs['options']).empty?
  end
  errors << file unless ids.uniq == ids
end
abort errors.join("\n") unless errors.empty?
puts 'Checked local Markdown links and issue forms.'

Dir['.github/workflows/*.{yml,yaml}'].each do |workflow|
  jobs = YAML.safe_load(File.read(workflow, encoding: 'UTF-8')).fetch('jobs')
  jobs.each_value do |job|
    ([job] + Array(job['steps'])).each do |step|
      action = step['uses']
      next unless action && !action.start_with?('./')
      abort "#{workflow}: pin #{action} to a full commit" unless action.match?(/@[a-f0-9]{40}\z/)
    end
  end
end
puts 'All external actions are pinned.'
