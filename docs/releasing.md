# Releasing Tether

How a release is built and what it needs. The decisions behind it are in
[ADR 0007](adr/0007-update-feed-and-signing-keys.md) and the M10 plan (`.claude/plans/2026-12-20-m10-ship-it.md`).

## Cutting a release

1. Set `MARKETING_VERSION` in the Xcode project to the new version (both configurations), commit, merge to `main`.
2. Tag and push: `git tag v0.1.1 && git push origin v0.1.1`.
3. The **Release** workflow (`.github/workflows/release.yml`) runs `scripts/release.sh`, then publishes a GitHub Release
   with `Tether-<version>.dmg` and `appcast.xml`. Installed copies find it through
   `https://github.com/jmcconne10/tether/releases/latest/download/appcast.xml`.
4. The workflow also updates the Homebrew cask in `jmcconne10/homebrew-tap`.

A release marked "pre-release" is never "latest", so installed copies don't see it.

`CFBundleVersion`, which Sparkle compares, is the workflow's run number plus 100. It only goes up.

## Running the release script locally

The same script works on the owner's Mac, which is the fallback if CI breaks:

```sh
NOTARY_PROFILE=tether-notary scripts/release.sh 0.1.0 <build-number>
```

- `tether-notary` is a `notarytool` keychain profile (`xcrun notarytool store-credentials`).
- Sparkle's private key is read from the login Keychain.
- `SKIP_NOTARIZE=1` skips notarization for a quick check. `DOWNLOAD_URL_PREFIX` changes where the appcast says the DMG
  is (local update tests).
- `hdiutil` has to mount the new disk image, so run the script from a normal terminal (not a sandboxed tool).

Output goes to `build/release/` (gitignored).

## GitHub secrets

Repository → Settings → Secrets and variables → Actions:

| Secret | What it is | Where the original lives |
|---|---|---|
| `DEVELOPER_ID_P12` | The Developer ID Application certificate and key, exported as `.p12`, base64 (`base64 -i cert.p12 \| pbcopy`) | Owner's backup (file) |
| `DEVELOPER_ID_P12_PASSWORD` | The `.p12`'s password | Passwords app |
| `NOTARY_KEY_P8` | Contents of the App Store Connect API key file `AuthKey_<id>.p8` | Owner's backup (file) |
| `NOTARY_KEY_ID` | That key's Key ID | App Store Connect → Users and Access → Integrations |
| `NOTARY_ISSUER` | The Issuer ID shown above the key list | Same page |
| `SPARKLE_PRIVATE_KEY` | The one-line Sparkle private key (`generate_keys -x`) | Passwords app |
| `HOMEBREW_TAP_TOKEN` | Fine-grained token with Contents read/write on `jmcconne10/homebrew-tap` only | GitHub → Settings → Developer settings |

Secrets aren't passed to workflows triggered from forks, and the Release workflow runs only for tags pushed to this
repository.

## If a key is lost or leaks

- **Notarization key:** revoke it in App Store Connect, make a new one, update the three `NOTARY_*` secrets and the
  local `tether-notary` profile.
- **Sparkle key or Developer ID certificate:** losing one is recoverable; losing both is not (ADR 0007). Ship an update
  signed by the one you still have that carries the replacement for the other. See Sparkle's "Rotating signing keys".
- **Tap token:** revoke it on GitHub and make a new one.
