#!/bin/bash
set -euo pipefail

# Only run in remote (cloud) environments
if [ "${CLAUDE_CODE_REMOTE:-}" != "true" ]; then
  exit 0
fi

cd "$CLAUDE_PROJECT_DIR"

# Patch bundler resolver to allow Rails 3.2.8 (which requires bundler ~> 1.0)
# to be installed with modern bundler 2.x/3.x/4.x.
# Rails 3.2.8 gemspec declares `bundler ~> 1.0`; we strip that dep from the
# resolver's hash so the PubGrub solver never tries to satisfy it.
for BUNDLER_RESOLVER in $(find /opt/rbenv /usr/local /usr/lib -name "resolver.rb" -path "*/bundler/*" 2>/dev/null); do
  if grep -q "d\.name == package\.name }" "$BUNDLER_RESOLVER" 2>/dev/null; then
    sed -i 's/d\.name == package\.name }/d.name == package.name || d.name == "bundler" }/' "$BUNDLER_RESOLVER"
  fi
done

# Install Ruby gems
bundle install

# Ensure ruby's bin dir is in PATH (needed for gems with old-style bin/ executables)
RUBY_BINDIR=$(ruby -e "require 'rbconfig'; puts RbConfig::CONFIG['bindir']" 2>/dev/null || true)
if [ -n "$RUBY_BINDIR" ]; then
  export PATH="$RUBY_BINDIR:$PATH"
fi

# Apply Ruby 3.x compatibility patches to installed gems.
# A fresh container starts with unpatched gem files; these sed commands are idempotent.

AS_DIR=$(bundle show activesupport)
AR_DIR=$(bundle show activerecord)
AA_DIR=$(bundle show activeadmin)
CHOICES_DIR=$(bundle show choices)

# activesupport time_zone.rb: circular default argument now=now (Ruby 3.x syntax error)
TZ_FILE="$AS_DIR/lib/active_support/values/time_zone.rb"
grep -q 'def parse(str, now=now)' "$TZ_FILE" && \
  sed -i 's/def parse(str, now=now)/def parse(str, now=nil); now ||= self.now/' "$TZ_FILE"

# activesupport duplicable.rb: BigDecimal.new() removed in Ruby 3.3
DUP_FILE="$AS_DIR/lib/active_support/core_ext/object/duplicable.rb"
grep -q "BigDecimal\.new(" "$DUP_FILE" && \
  sed -i "s/BigDecimal\.new('4\.56')/BigDecimal('4.56')/" "$DUP_FILE"

# activerecord scoping/named.rb: Proc.new without a block raises in Ruby 3.x
NAMED_FILE="$AR_DIR/lib/active_record/scoping/named.rb"
grep -q 'def scope(name, scope_options = {})$' "$NAMED_FILE" && \
  sed -i 's/def scope(name, scope_options = {})$/def scope(name, scope_options = {}, \&block)/' "$NAMED_FILE"
grep -q 'Proc\.new.*block_given?' "$NAMED_FILE" && \
  sed -i 's/Module\.new(&Proc\.new) if block_given?/Module.new(\&block) if block/' "$NAMED_FILE"

# activeadmin helpers/collection.rb: circular default arguments (Ruby 3.x syntax error)
COLL_FILE="$AA_DIR/lib/active_admin/helpers/collection.rb"
grep -q 'def collection_size(collection=collection)' "$COLL_FILE" && \
  sed -i 's/def collection_size(collection=collection)/def collection_size(collection=nil); collection ||= self.collection/' "$COLL_FILE"
grep -q 'def collection_is_empty?(collection=collection)' "$COLL_FILE" && \
  sed -i 's/def collection_is_empty?(collection=collection)/def collection_is_empty?(collection=nil); collection ||= self.collection/' "$COLL_FILE"

# choices.rb: YAML::load without aliases: true causes Psych::BadAlias in Ruby 3.x
CHOICES_FILE="$CHOICES_DIR/lib/choices.rb"
grep -q 'YAML::load(content)' "$CHOICES_FILE" && \
  sed -i 's/YAML::load(content)/YAML::load(content, aliases: true)/' "$CHOICES_FILE"

# activesupport core_ext/load_error.rb: calling self.message causes infinite recursion
# with Ruby 3.x bundled_gems.rb, which overrides LoadError#message to call path.
# Fix: use the original Exception#message via UnboundMethod to break the cycle.
LOAD_ERR_FILE="$AS_DIR/lib/active_support/core_ext/load_error.rb"
if grep -q 'message =~ regex' "$LOAD_ERR_FILE"; then
  sed -i '/REGEXPS\.find do |regex|/i\      original_message = Exception.instance_method(:message).bind(self).call rescue ""' "$LOAD_ERR_FILE"
  sed -i 's/        message =~ regex/        original_message =~ regex/' "$LOAD_ERR_FILE"
fi

# activerecord sqlite3_adapter.rb: hardcoded gem 'sqlite3', '~> 1.3.5' rejects 1.7.x
SQLITE_FILE="$AR_DIR/lib/active_record/connection_adapters/sqlite3_adapter.rb"
grep -q "gem 'sqlite3', '~> 1\.3\.5'" "$SQLITE_FILE" && \
  sed -i "s/gem 'sqlite3', '~> 1\.3\.5'/gem 'sqlite3', '>= 1.3.5'/" "$SQLITE_FILE"

AP_DIR=$(bundle show actionpack)

# activesupport notifications/fanout.rb: Proc.new as default argument raises in Ruby 3.x;
# also callers pass subscriber objects as the second positional argument, so we accept both.
FANOUT_FILE="$AS_DIR/lib/active_support/notifications/fanout.rb"
grep -q 'def subscribe(pattern = nil, block = Proc\.new)' "$FANOUT_FILE" && \
  sed -i 's/def subscribe(pattern = nil, block = Proc\.new)/def subscribe(pattern = nil, callable = nil, \&blk)\n        block = callable || blk/' "$FANOUT_FILE"

# activesupport core_ext/time/calculations.rb: compare_with_coercion raises Date::Error
# when comparing a Time with a non-date string (e.g. "$LABEL" in fixture loading).
TIMECALC_FILE="$AS_DIR/lib/active_support/core_ext/time/calculations.rb"
grep -q 'other\.is_a?(Time) ? compare_without_coercion(other\.to_time) : to_datetime <=> other' "$TIMECALC_FILE" && \
  sed -i 's/other\.is_a?(Time) ? compare_without_coercion(other\.to_time) : to_datetime <=> other/other.is_a?(Time) ? compare_without_coercion(other.to_time) : begin; to_datetime <=> other; rescue Date::Error, ArgumentError; nil; end/' "$TIMECALC_FILE"

# actionpack routing/route_set.rb: frozen string literal causes FrozenError on << append
ROUTESET_FILE="$AP_DIR/lib/action_dispatch/routing/route_set.rb"
grep -q '\.to_s$' "$ROUTESET_FILE" && \
  sed -i 's/\(script_name\.blank? ? _generate_prefix(options) : script_name\.chomp.*\)\.to_s$/\1.to_s.dup/' "$ROUTESET_FILE"

# actionpack testing assertions/response.rb: Fixnum removed in Ruby 3.x (use Integer)
RESPONSE_ASSERT_FILE="$AP_DIR/lib/action_dispatch/testing/assertions/response.rb"
grep -q 'type\.is_a?(Fixnum)' "$RESPONSE_ASSERT_FILE" && \
  sed -i 's/type\.is_a?(Fixnum)/type.is_a?(Integer)/' "$RESPONSE_ASSERT_FILE"

# Set up development and test databases (rake test checks dev DB migration status first)
bundle exec rake db:schema:load 2>/dev/null || true
bundle exec rake db:migrate RAILS_ENV=test 2>/dev/null || bundle exec rake db:schema:load RAILS_ENV=test
