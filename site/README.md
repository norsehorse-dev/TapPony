# tappony.app well-known files

Both files are served from `https://tappony.app/.well-known/` with no redirects.

- `apple-app-site-association`: no file extension, served as `application/json`. It lets iPhones open `https://tappony.app/t/...` launch links in TapPony, including from background tag reading.
- `assetlinks.json`: verifies the Android App Links for the same path. Lists two SHA-256 fingerprints: the release keystore (F-Droid and GitHub builds) and the Google Play app signing key (Play installs, from Play Console > App integrity > App signing). Both are colon-separated uppercase hex as `keytool -list -v` prints it. To test App Links on debug builds, add a second entry for the package `com.tappony.android.debug` with the debug key's fingerprint.

The rest of the site (index, privacy, support, receiver docs) is built on the Pony family shell and lands here in a later step.
