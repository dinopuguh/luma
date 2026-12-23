cask "luma" do
  version "0.1.0"
  sha256 "7fb83ce28f168379ccbaf1e3842e8325fc79c4bec8f0b936a0f22a5aadb70cad"

  url "https://github.com/dinopuguh/luma/releases/download/v#{version}/Luma-#{version}.zip"
  name "Luma"
  desc "Menu bar brightness control for every connected display"
  homepage "https://github.com/dinopuguh/luma"

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "Luma.app"

  # Luma is ad-hoc signed, not notarized: clear the quarantine flag so Gatekeeper lets it open.
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Luma.app"]
  end

  uninstall quit: "com.dinopuguh.luma"

  zap trash: "~/Library/Preferences/com.dinopuguh.luma.plist"
end
