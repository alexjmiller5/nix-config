# requires: nix
# Check the generated Brewfile guard without touching App Store state.
require "fileutils"
require "json"
require "tmpdir"
homebrew = "#{File.expand_path("..", __dir__)}#darwinConfigurations.mac-mini.config.homebrew"
read = ->(attr) { JSON.parse(`nix eval --json '#{homebrew}.#{attr}' 2>/dev/null`) }
guard = read.("extraConfig")
apps = read.("masApps").transform_values(&:to_s)
abort "Missing App Store receipt guard" unless guard.include?("_MASReceipt")
abort "Expected Flighty and Xcode among the App Store apps" unless apps.key?("Flighty") && apps.key?("Xcode")

Dir.mktmpdir do |dir|
  code = guard.gsub("/Applications/", "#{dir}/")
  apps.each_key do |installed|
    apps.each_key do |app|
      receipt = "#{dir}/#{app}.app/Contents/_MASReceipt/receipt"
      FileUtils.mkdir_p(File.dirname(receipt))
      FileUtils.rm_f(receipt)
      File.write(receipt, "synthetic") if app == installed
    end
    ENV["HOMEBREW_BUNDLE_MAS_SKIP"] = "existing"
    eval(code)
    expected = ["existing", apps.fetch(installed)]
    abort "Wrong App Store skip list for #{installed}" unless ENV["HOMEBREW_BUNDLE_MAS_SKIP"].split == expected
  end
end
puts "App Store receipt guard: passed"
