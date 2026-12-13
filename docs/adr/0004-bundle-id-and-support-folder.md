# Bundle ID io.github.jmcconne10.tether and support folder

- **Status:** Accepted
- **Date:** 2026-12-13

macOS identifies an app by its bundle ID, so this has to be chosen before the first signed release. We
decided that **the app's bundle ID is `io.github.jmcconne10.tether`, the helper's is
`io.github.jmcconne10.tether.hook`, and the support folder is `~/Library/Application Support/Tether/`**.
That folder holds the socket, config backups and install records.

This is hard to reverse. macOS keys notification permission, preferences (`UserDefaults`) and Keychain
items to the bundle ID, and the signing identity and Sparkle updates rely on it too. Changing it after
release would make macOS treat Tether as a different app: users would lose their settings and
permissions, and updates from the old app might not reach the new one. The reverse-DNS ID is based on the
project's GitHub account, which is its public home, so it doesn't depend on owning a domain.

## Considered options

- **`com.joemcconnell.tether`:** ties the ID to a personal domain name instead of to the project's
  public home.
- **`dev.agenttether.tether`:** ties the ID to a product domain the project would have to register and
  keep.
- **`io.github.jmcconne10.tether`:** chosen.

Details: [docs/research.md §9](../research.md#9-decisions-from-review-2026-12-13)
