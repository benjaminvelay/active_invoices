Gem::Specification.new do |s|
  s.name        = 'bcrypt-ruby'
  s.version     = '3.0.1'
  s.summary     = 'bcrypt-ruby stub delegating to bcrypt gem'
  s.description = 'Compatibility shim: satisfies bcrypt-ruby dependency without BSD util.h'
  s.authors     = ['stub']
  s.files       = Dir['lib/**/*']
  s.add_dependency 'bcrypt', '>= 3.1'
end
