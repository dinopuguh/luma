# Security

## What Luma can and cannot do

Luma is a small, dependency-free Swift app. You can audit the whole thing in `Sources/Luma/`.

- **No network access.** There is no networking code: no updates check, analytics or telemetry.
- **No other programs.** It never launches shell commands or helper processes.
- **No third-party code.** It links only Apple system frameworks; the Swift package has no dependencies.
- **Keyboard:** the optional brightness-key feature uses an event tap that subscribes **only** to
  system-defined media/brightness key events (`NX_SYSDEFINED`), never ordinary key presses, so it
  cannot see what you type. It only runs if you enable it and grant Accessibility access.
- **Data stored:** brightness values and preferences in `~/Library/Preferences/com.dinopuguh.luma.plist`.
- **Hardware access:** DDC/CI writes to VCP code `0x10` (brightness) only, plus the system brightness
  API and the display gamma table, which is restored to your ColorSync profile when Luma quits.

## How releases are protected

- Every release zip is built by GitHub Actions on GitHub-hosted runners from the tagged commit, never
  on a personal machine.
- Each zip carries a signed [build provenance attestation](https://docs.github.com/en/actions/security-guides/using-artifact-attestations-to-establish-provenance-for-builds)
  (Sigstore). Check that a download was built by this repository's workflow:

  ```sh
  gh attestation verify Luma-X.Y.Z.zip --repo dinopuguh/luma
  ```

- The Homebrew cask pins the zip's SHA-256, so Homebrew refuses a file that was changed after release.
  `SHA256SUMS.txt` is attached to every release as well.
- The app is signed with the hardened runtime, which blocks code injection (`DYLD_*` variables,
  unsigned libraries).
- Every release is signed with the same self-signed **Luma Code Signing** certificate. Its private
  key lives only in the maintainer's keychain and as an encrypted GitHub Actions secret, used only
  by the tag-triggered release job. Check an installed copy:

  ```sh
  codesign -d -r- /Applications/Luma.app
  # designated => identifier "com.dinopuguh.luma" and
  #   certificate leaf = H"286337e1f25ac487ff9290a7bf399761c3db84ba"
  ```

  Certificate SHA-256 fingerprint:
  `91:10:CA:BF:35:E3:D2:2C:68:D6:9B:EC:74:EC:91:AE:5B:E3:C5:7D:20:7F:69:AD:BF:B5:E6:88:28:0A:9A:AC`
- Workflow actions are pinned to full commit SHAs and kept current by Dependabot. CodeQL
  (`security-extended` queries) scans every push and runs weekly.

Luma is not notarized by Apple because it has no paid Developer ID. The cask therefore removes the
quarantine flag after Homebrew has checked the download's checksum.

## Reporting a vulnerability

Please use [GitHub private vulnerability reporting](https://github.com/dinopuguh/luma/security/advisories/new)
rather than a public issue.
