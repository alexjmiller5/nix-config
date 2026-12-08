# Check the generated Brewfile guard without touching App Store state.
require "fileutils"
require "tmpdir"
source = File.read(File.expand_path("../hosts/mac-mini.nix", __dir__))
guard = source[/homebrew.extraConfig = ''\n(.*?)\n  '';/m, 1]
abort "Missing App Store receipt guard" unless guard

Dir.mktmpdir do |dir|
  code = guard.gsub("/Applications/", "#{dir}/")
  apps = { "Flighty" => "1358823008", "Xcode" => "497799835" }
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
