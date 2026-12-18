require 'json'
package = JSON.parse(File.read(File.join(__dir__, 'package.json')))

Pod::Spec.new do |s|
  s.name = 'StingHealth'
  s.version = package['version']
  s.summary = 'Apple Santé (HealthKit) pour STING'
  s.license = { :type => 'Proprietary', :text => 'STING' }
  s.homepage = 'https://github.com/2dvb68mzvv-web/Sting'
  s.author = 'STING'
  s.source = { :git => 'https://github.com/2dvb68mzvv-web/Sting.git', :tag => s.version.to_s }
  s.source_files = 'ios/Plugin/**/*.{swift,h,m}'
  s.ios.deployment_target = '15.0'
  s.frameworks = 'HealthKit'
  s.dependency 'Capacitor'
  s.swift_version = '5.1'
end
