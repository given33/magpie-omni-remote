require 'json'
require 'open3'
require 'pathname'

host_root = __dir__
lock = JSON.parse(File.read(File.join(host_root, 'scripts/t3-rn-lock.json')))
mobile_root = ENV['T3_RN_MOBILE_DIR']
if mobile_root.nil? || mobile_root.empty?
  mobile_root = Pod::Executable.execute_command('node', [File.join(host_root, 'scripts/prepare-t3-rn.mjs'), '--print-mobile-dir']).strip
end
mobile_root = File.realpath(mobile_root)
# Expo's generated modules-provider command runs from the host Podfile directory.
# Resolve Expo through the separate app workspace without copying node_modules.
ENV['NODE_PATH'] = [File.join(mobile_root, 'node_modules'), ENV['NODE_PATH']].compact.join(File::PATH_SEPARATOR)
raise 'Run scripts/prepare-t3-rn.mjs before pod install' unless File.file?(File.join(mobile_root, 'index.magpie.ts'))
# EXConstants embeds this path in its native manifest-generation phase. Use the
# same isolated config as JS bundling, never the standalone Expo app config.
ENV['PROJECT_ROOT'] = File.join(mobile_root, '.generated/magpie-bundle')
raise 'Prepare the Magpie bundle config before pod install' unless File.file?(File.join(ENV['PROJECT_ROOT'], 'app.json'))

require File.join(mobile_root, 'node_modules/expo/scripts/autolinking')

excluded_modules = lock.fetch('excludedNativeModules')
if defined?(Expo::PrecompiledModules)
  # Expo 58's secondary resolver assumes a conventional <app>/ios Podfile.
  # Anchor only its package discovery to the RN app; keep CocoaPods at host_root.
  Expo::PrecompiledModules.singleton_class.prepend(Module.new do
    define_method(:invoke_autolinking) do |subcommand, platform:|
      args = ['node', '--no-warnings', '--eval', "require('expo/bin/autolinking')",
              'expo-modules-autolinking', subcommand, '--platform', platform, '--json',
              '--project-root', mobile_root, '--exclude', *excluded_modules]
      args.concat(['--source-dir', host_root]) if subcommand == 'react-native-config'
      stdout, stderr, status = Open3.capture3(*args, :chdir => mobile_root)
      raise "expo-modules-autolinking #{subcommand} failed: #{stderr}" unless status.success?

      JSON.parse(stdout)
    end

    # Repo detection and standalone SPM output roots must not use the host's parent.
    define_method(:find_repo_root) do |start_dir = nil|
      super(start_dir || mobile_root)
    end

    define_method(:scan_node_modules_configs) do |_project_root|
      super(mobile_root)
    end

    define_method(:resolve_external_package_root) do |npm_package, _repo_root|
      react_native_config.dig('dependencies', npm_package, 'root') ||
        File.join(mobile_root, 'node_modules', npm_package)
    end

    private :invoke_autolinking, :find_repo_root, :scan_node_modules_configs, :resolve_external_package_root
  end)
end

# Expo 58 otherwise discovers packages from the host instead of the RN app,
# and does not propagate provider-generation failures from pod install.
Expo::AutolinkingManager.prepend(Module.new do
  define_method(:generate_modules_provider_command_args) do |target_name, target_path|
    args = super(target_name, target_path)
    unless args.include?('--project-root')
      args.insert(args.index('--packages') || args.length, '--project-root', mobile_root)
    end
    args
  end

  define_method(:generate_modules_provider) do |target_name, target_path|
    stdout, stderr, status = Open3.capture3(*generate_modules_provider_command_args(target_name, target_path), :chdir => mobile_root)
    unless status.success? && File.file?(target_path)
      raise "Expo modules provider generation failed (exit #{status.exitstatus}, output: #{target_path}):\n#{stderr}\nstdout:\n#{stdout}"
    end
  end
end)

# The Xcode phase runs separately from CocoaPods and needs the same app root
# and module resolution path. Fail closed if Expo changes the script template.
Expo::ProjectIntegrator.singleton_class.prepend(Module.new do
  define_method(:generate_support_script) do |autolinking_manager, target_name, modules_provider_path, entitlement_path|
    script = super(autolinking_manager, target_name, modules_provider_path, entitlement_path)
    script = script.sub("set -eo pipefail\n") do |header|
      "#{header}export NODE_PATH=\"#{File.join(mobile_root, 'node_modules')}:${NODE_PATH:-}\"\n"
    end
    script = script.sub('--app-root ') { "--project-root \"#{mobile_root}\" --app-root " }
    unless script.include?('export NODE_PATH=') && script.include?('--project-root ')
      raise 'Expo modules provider support script is missing NODE_PATH or --project-root'
    end
    script
  end
end)

require File.join(mobile_root, 'node_modules/react-native/scripts/react_native_pods')

ENV['RCT_NEW_ARCH_ENABLED'] = '1'
ENV['USE_HERMES'] = '1'
ENV['EXPO_NO_DOTENV'] = '1'
platform :ios, '18.0'
project 'MagpieOmni.xcodeproj'
prepare_react_native_project!

react_native_path = File.join(mobile_root, 'node_modules/react-native')

target 'MagpieOmni' do
  # These excludes apply to both Expo's modules provider and RN's native/codegen graph.
  # The official local Expo modules are discovered under mobile_root/modules.
  use_expo_modules!(:projectRoot => mobile_root, :exclude => excluded_modules,
                    :providerName => 'MagpieAutolinkedModulesProvider.swift')
  config_command = [
    'node', '--no-warnings', '--eval',
    "process.chdir(process.argv[1]); process.argv.splice(1, 1); require('expo/bin/autolinking')",
    mobile_root, 'expo-modules-autolinking',
    'react-native-config', '--json', '--platform', 'ios',
    '--project-root', mobile_root, '--source-dir', host_root,
    '--exclude', *excluded_modules
  ]
  # RN's autolinking helper discards stderr. Surface failures before it runs the
  # same command, with package discovery anchored to the separate mobile app.
  stdout, stderr, status = Open3.capture3(*config_command)
  unless status.success?
    raise "react-native-config failed (exit #{status.exitstatus}):\n#{stderr}\nstdout (first 4096 chars):\n#{stdout[0, 4096]}"
  end
  config = use_native_modules!(config_command)
  use_react_native!(
    :path => config[:reactNativePath],
    :app_path => mobile_root,
    :config_file_dir => mobile_root,
    :hermes_enabled => true,
    :fabric_enabled => true,
    :privacy_file_aggregation_enabled => true
  )

  target 'MagpieOmniTests' do
    inherit! :search_paths
  end

  # TaskIsland is deliberately outside this target tree: it does not link RN/Expo.
  post_install do |installer|
    react_native_post_install(installer, react_native_path, :mac_catalyst_enabled => false)
    installer.pods_project.targets.each do |pod_target|
      pod_target.build_configurations.each do |configuration|
        configuration.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
        # Expo manifests and RN/Nitro codegen read the separate pnpm workspace.
        configuration.build_settings['ENABLE_USER_SCRIPT_SANDBOXING'] = 'NO'
        # GhosttyKit ships arm64 device and simulator slices, no x86_64 slice.
        configuration.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'x86_64'
      end
    end
    # Only undeclared podspec versions need a fallback from the Swift 6 host.
    # Keep every explicit Expo/T3 pod version and the app/test targets unchanged.
    installer.pod_targets.each do |pod_target|
      next unless pod_target.root_spec.swift_versions.empty?

      native_target = installer.pods_project.targets.find { |target| target.name == pod_target.label } ||
        installer.pods_project.targets.find { |target| target.name == pod_target.name }
      next unless native_target

      native_target.build_configurations.each do |configuration|
        configuration.build_settings['SWIFT_VERSION'] = '5.0'
      end
    end
    installer.aggregate_targets.map(&:user_project).uniq.each do |user_project|
      user_project.native_targets.select { |target| ['MagpieOmni', 'MagpieOmniTests'].include?(target.name) }.each do |target|
        target.build_configurations.each do |configuration|
          configuration.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '18.0'
          configuration.build_settings['EXCLUDED_ARCHS[sdk=iphonesimulator*]'] = 'x86_64'
        end
      end
      user_project.save
    end
  end
end
