# Fügt dem Xcode-Projekt die Sperrbildschirm-Erweiterung "SomnusLive" hinzu (einmalig).
# Aufruf auf einem Mac im Ordner ios/:  ruby ../tool/add_live_activity_target.rb
require 'xcodeproj'

project = Xcodeproj::Project.open('Runner.xcodeproj')
if project.targets.any? { |t| t.name == 'SomnusLive' }
  puts 'SomnusLive ist schon vorhanden.'
  exit 0
end
app = project.targets.find { |t| t.name == 'Runner' }

ext = project.new_target(:app_extension, 'SomnusLive', :ios, '16.2', nil, :swift)
ext.add_build_configuration('Profile', :release) unless ext.build_configurations.any? { |c| c.name == 'Profile' }

group = project.main_group.new_group('SomnusLive', 'SomnusLive')
bundle_ref = group.new_file('SomnusLiveBundle.swift')
shared_ref = group.new_file('SomnusAlarmAttributes.swift')
group.new_file('Info.plist')
xcconfig_ref = group.new_file('SomnusLive.xcconfig')

ext.add_file_references([bundle_ref, shared_ref])
app.add_file_references([shared_ref])

app_release = app.build_configurations.find { |c| c.name == 'Release' }
team = app_release && app_release.build_settings['DEVELOPMENT_TEAM']

ext.build_configurations.each do |c|
  c.base_configuration_reference = xcconfig_ref
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.somnus.sunmask.LiveActivity'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['INFOPLIST_FILE'] = 'SomnusLive/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '16.2'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['DEVELOPMENT_TEAM'] = team if team
  s['SKIP_INSTALL'] = 'YES'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
end

# Erweiterung in die App einbetten – vor "Thin Binary", sonst meldet Xcode einen Zyklus.
embed = app.new_copy_files_build_phase('Embed Foundation Extensions')
embed.symbol_dst_subfolder_spec = :plug_ins
bf = embed.add_file_reference(ext.product_reference, true)
bf.settings = { 'ATTRIBUTES' => ['RemoveHeadersOnCopy'] }
thin = app.build_phases.find { |p| p.respond_to?(:name) && p.name == 'Thin Binary' }
if thin
  app.build_phases.delete(embed)
  app.build_phases.insert(app.build_phases.index(thin), embed)
end
app.add_dependency(ext)

project.save
puts 'SomnusLive hinzugefügt.'
