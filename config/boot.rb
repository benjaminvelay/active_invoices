require 'rubygems'

# Ruby 3.x compatibility shims for Rails 3.2.8 and its gem dependencies.
# These must be applied before gems load, so they live here in boot.rb.

# File.exists? was removed in Ruby 3.2 (use File.exist?)
class File
  class << self
    alias_method :exists?, :exist? unless method_defined?(:exists?)
  end
end

# BigDecimal.new was removed in Ruby 3.3 (use BigDecimal())
require 'bigdecimal'
class BigDecimal
  def self.new(value, *args)
    BigDecimal(value.to_s, *args)
  end
end unless BigDecimal.respond_to?(:new)

# Psych 4+ (Ruby 3.1+) changed YAML.load to safe mode, blocking Time/Symbol/etc.
# Restore the pre-Psych-4 behavior by permitting the classes that Rails 3.2.8
# and its gems rely on. We use safe_load with permitted_classes rather than
# unsafe_load so that only known safe classes are deserialized.
require 'psych'
require 'date'
if Psych.respond_to?(:safe_load) && Psych::VERSION >= "4.0"
  YAML_PERMITTED_CLASSES = [Symbol, BigDecimal, Time, Date, DateTime].freeze
  module Psych
    class << self
      def load(yaml, **opts)
        permitted = opts.delete(:permitted_classes) { [] }
        aliases   = opts.delete(:aliases) { true }
        safe_load(yaml, permitted_classes: (YAML_PERMITTED_CLASSES + permitted).uniq,
                        aliases: aliases,
                        **opts.slice(:filename, :fallback, :symbolize_names, :freeze, :strict_integer))
      end
    end
  end
end

# Set up gems listed in the Gemfile.
ENV['BUNDLE_GEMFILE'] ||= File.expand_path('../../Gemfile', __FILE__)

require 'bundler/setup' if File.exist?(ENV['BUNDLE_GEMFILE'])
