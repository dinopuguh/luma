cask "luma" do
  version "0.1.0"
  sha256 "bf78540977ce1d9e585958f9168a22c32b2c44a073f6f3fa4dece72e455c21e0"

  url "https://github.com/dinopuguh/luma/releases/download/v#{version}/Luma-#{version}.zip"
  name "Luma"
  desc "Menu bar brightness control for every connected display"
  homepage "https://github.com/dinopuguh/luma"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "Luma.app"

  # Luma is signed with its own certificate but not notarized: once Homebrew has verified the
  # sha256 above, clear the quarantine flag so Gatekeeper lets it open.
  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-dr", "com.apple.quarantine", "{{appdir}}/Luma.app"],
        writable_paths: ["Luma.app"],
        writable_base:  :appdir
  end

  uninstall quit: "com.dinopuguh.luma"

  zap trash: "~/Library/Preferences/com.dinopuguh.luma.plist"
end
