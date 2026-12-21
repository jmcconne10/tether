# Update feed on GitHub Releases, and how the signing keys are kept

- **Status:** Accepted
- **Date:** 2026-12-20

From M10, every installed copy of Tether checks one feed URL for updates and trusts only updates signed with one Sparkle
EdDSA key and Tether's Developer ID certificate. Those values are baked into every copy people install. We decided:

- **The feed lives on GitHub Releases** at `https://github.com/jmcconne10/tether/releases/latest/download/appcast.xml`.
  Each release uploads its DMG and a one-item `appcast.xml` as assets, so nothing is hosted elsewhere and CI commits
  nothing to the repo. A release marked "pre-release" isn't "latest", so it never reaches installed copies.
- **The feed and the update are both signed**: `SUPublicEDKey`, `SURequireSignedFeed`, `SUVerifyUpdateBeforeExtraction`
  and `SURequireFeedBundleIdentifier` are on.
- **The Sparkle private key** is made once with Sparkle's `generate_keys` (it lands in the owner's login Keychain),
  exported with `generate_keys -x` into the `SPARKLE_PRIVATE_KEY` GitHub secret and into the owner's password manager (Apple
  Passwords) as a note. No copy stays on disk, and none is ever committed.
- **The Developer ID Application certificate** is exported as a password-protected `.p12`. The file is kept apart from
  its password (Apple's Passwords app can't hold files): the password in Passwords, with a note saying where the file is.
  A copy also goes into a GitHub secret for CI.

The two backups matter together. Sparkle lets an update change the EdDSA key *or* the Developer ID certificate, never
both, and with `SUVerifyUpdateBeforeExtraction` only through a notarized, stapled, Developer ID–signed DMG, which is what
Tether ships (sparkle-project.org/documentation, "Rotating signing keys", checked 2026-12-20). Losing one is recoverable
with an update signed by the other. Losing both leaves every installed copy unable to update, and its users would have
to download Tether again by hand.

The cost is that the feed URL ties Tether to GitHub: moving the project elsewhere needs one last release on GitHub whose
`SUFeedURL` points at the new home.

## Considered options

- **GitHub Pages or a file committed to `main`:** keeps a history of every version in the feed, but CI has to commit on
  each release. Delta updates, the main use for history, are out of scope.
- **The owner's own domain:** survives leaving GitHub, but it's something more to register, host and keep.
