# Fügt dem Xcode-Projekt das Widget "SomnusWidget" (Sperr-/Home-Bildschirm) und die
# App-Group-Berechtigungen hinzu (einmalig). Aufruf auf einem Mac im Ordner ios/:
#   ruby ../tool/add_widget_target.rb
require 'xcodeproj'

project = Xcodeproj::Project.open('Runner.xcodeproj')
if project.targets.any? { |t| t.name == 'SomnusWidget' }
  puts 'SomnusWidget ist schon vorhanden.'
  exit 0
end
app = project.targets.find { |t| t.name == 'Runner' }

# App: Berechtigung für die App Group
runner_group = project.main_group.find_subpath('Runner', false)
runner_group.new_file('Runner.entitlements') if runner_group
app.build_configurations.each do |c|
  c.build_settings['CODE_SIGN_ENTITLEMENTS'] = 'Runner/Runner.entitlements'
end

ext = project.new_target(:app_extension, 'SomnusWidget', :ios, '16.0', nil, :swift)
ext.add_build_configuration('Profile', :release) unless ext.build_configurations.any? { |c| c.name == 'Profile' }

group = project.main_group.new_group('SomnusWidget', 'SomnusWidget')
swift_ref = group.new_file('SomnusWidget.swift')
group.new_file('Info.plist')
group.new_file('SomnusWidget.entitlements')
xcconfig_ref = group.new_file('SomnusWidget.xcconfig')
ext.add_file_references([swift_ref])

app_release = app.build_configurations.find { |c| c.name == 'Release' }
team = app_release && app_release.build_settings['DEVELOPMENT_TEAM']

ext.build_configurations.each do |c|
  c.base_configuration_reference = xcconfig_ref
  s = c.build_settings
  s['PRODUCT_BUNDLE_IDENTIFIER'] = 'com.somnus.sunmask.Widget'
  s['PRODUCT_NAME'] = '$(TARGET_NAME)'
  s['INFOPLIST_FILE'] = 'SomnusWidget/Info.plist'
  s['GENERATE_INFOPLIST_FILE'] = 'NO'
  s['CODE_SIGN_ENTITLEMENTS'] = 'SomnusWidget/SomnusWidget.entitlements'
  s['SWIFT_VERSION'] = '5.0'
  s['IPHONEOS_DEPLOYMENT_TARGET'] = '16.0'
  s['TARGETED_DEVICE_FAMILY'] = '1,2'
  s['CODE_SIGN_STYLE'] = 'Automatic'
  s['DEVELOPMENT_TEAM'] = team if team
  s['SKIP_INSTALL'] = 'YES'
  s['MARKETING_VERSION'] = '$(FLUTTER_BUILD_NAME)'
  s['CURRENT_PROJECT_VERSION'] = '$(FLUTTER_BUILD_NUMBER)'
  s['LD_RUNPATH_SEARCH_PATHS'] = ['$(inherited)', '@executable_path/Frameworks', '@executable_path/../../Frameworks']
end

# Widget in die App einbetten – vor "Thin Binary", sonst meldet Xcode einen Zyklus.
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
puts 'SomnusWidget hinzugefügt.'
