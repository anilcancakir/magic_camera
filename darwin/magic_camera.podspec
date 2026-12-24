Pod::Spec.new do |s|
  s.name             = 'magic_camera'
  s.version          = '1.0.0'
  s.summary          = 'Camera plugin for Flutter: the iOS and macOS half.'
  s.description      = <<-DESC
Registers the magic_camera method channel on iOS and macOS.
                       DESC
  s.homepage         = 'https://anilcancakir.com/magic/camera'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'Anılcan Çakır' => 'anilcan.cakir@gmail.com' }

  s.source           = { :path => '.' }
  s.source_files     = 'magic_camera/Sources/magic_camera/**/*'

  s.ios.dependency 'Flutter'
  s.osx.dependency 'FlutterMacOS'

  s.ios.deployment_target = '15.0'
  s.osx.deployment_target = '12.0'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
