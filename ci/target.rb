require 'xcodeproj'
pr = Xcodeproj::Project.open('Tree House.xcodeproj'); app = pr.targets.find { |t| t.name == 'Tree House' }
t = pr.new_target(:ui_test_bundle, 'UITests', :ios, '17.0'); t.add_dependency(app)
t.add_file_references([pr.main_group.new_file('ci/UITests.swift')])
t.build_configurations.each { |c| c.build_settings.merge!('TEST_TARGET_NAME'=>'Tree House','SWIFT_VERSION'=>'5.0','GENERATE_INFOPLIST_FILE'=>'YES','PRODUCT_BUNDLE_IDENTIFIER'=>'ci.uitests','PRODUCT_NAME'=>'UITests') }
pr.save
s = Xcodeproj::XCScheme.new; s.add_build_target(app); s.add_test_target(t); s.save_as(pr.path, 'CI')
