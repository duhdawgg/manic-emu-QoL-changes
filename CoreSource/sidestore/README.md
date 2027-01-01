# SideStore with the sign-in fixed (Apple error -20970)

Since December 25, 2026 Apple refuses a sign-in that doesn't name the app it comes from, and since January 1, 2027 one with the
all-zero serial number too. SideStore's published versions show it as a wrong password. This is SideStore's own code
(https://github.com/SideStore/SideStore, commit in `.github/workflows/build-sidestore.yml`, AGPL-3.0) with two small patches:

- `sidesign.patch` (SideSign): a sign-in names SideStore (`X-Apple-Client-App-Name`, `X-Apple-I-Client-Bundle-Id`) and sends the same
  user agent and serial number as the anisette identity; the default client info says "Mac OS X" (Apple answers "macOS" with a 503).
- `sidestore.patch`: serial number `C02000010000` unless one is set in Anisette Client Configuration.

The same headers as isideload 2.4.9 (iLoader) and LiveContainer's SideSign, which found them. Use SideStore's own version again once it has a fix.
Build: Actions > "Build SideStore (sign-in fix)" > Run workflow. It only runs by hand.
