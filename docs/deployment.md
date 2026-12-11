# Deploy to App Store Connect

## Prerequisites

- Active [Apple Developer Program](https://developer.apple.com/programs/) membership ($99/yr)
- App record created in [App Store Connect](https://appstoreconnect.apple.com) with bundle ID `dev.markcwatson.atlix`
- Xcode signed with your distribution certificate (Runner → Signing & Capabilities → select your team)

## 1. Bump the build number

Each upload requires a unique build number. Increment the `+N` portion in `pubspec.yaml`:

```yaml
version: 1.0.11+8 # +N must be higher than the last uploaded build
```

Conventions:

- Keep the marketing version (`1.0.11`) while a release is in TestFlight and
  bump only `+N` for each upload.
- Bump `+N` in the same commit as the change being shipped, and say so in the
  message, e.g. `...; bump build to 1.0.11+8`.
- Add an entry to [CHANGELOG.md](../CHANGELOG.md) for each build.

## 2. Build the release archive

```bash
flutter clean
flutter pub get
flutter build ipa --release --dart-define-from-file=.env
```

This produces an `.xcarchive` in `build/ios/archive/` and an `.ipa` in `build/ios/ipa/`.

## 3. Upload

### From the command line

This is how TestFlight builds are uploaded day to day. Create an export
options plist once (it can live outside the repo, e.g. `/tmp/ExportOptions_upload.plist`):

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>destination</key><string>upload</string>
  <key>method</key><string>app-store-connect</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>N2YD8MQU26</string>
</dict>
</plist>
```

Then, after `flutter build ipa` in step 2:

```bash
xcodebuild -exportArchive \
  -archivePath build/ios/archive/Runner.xcarchive \
  -exportOptionsPlist /tmp/ExportOptions_upload.plist \
  -exportPath /tmp/atlix-upload \
  -allowProvisioningUpdates
```

With `destination` set to `upload`, this signs the archive and sends it
straight to App Store Connect. The whole build and upload takes about 4 to 5
minutes. Warnings about missing Mapbox dSYMs and the upcoming iOS SDK
requirement are expected and don't block the upload.

### Via Xcode

```bash
open build/ios/archive/Runner.xcarchive
```

This opens the Xcode **Organizer** window:

1. Select the archive and click **Distribute App**
2. Choose **App Store Connect** → **Upload**
3. Follow the signing and validation prompts
4. Wait for the upload to complete

## 4. TestFlight

After upload, the build takes ~10–30 minutes to process in App Store Connect:

1. Go to **App Store Connect → TestFlight**
2. Answer the **Export Compliance** question (select "No" if the app only uses HTTPS)
3. **Internal testers** (up to 100) — available immediately, no review needed
4. **External testers** (up to 10,000) — requires a brief Beta App Review

## 5. Submit for App Store review

1. In App Store Connect, go to your app → **App Store** tab
2. Fill in screenshots, description, keywords, promotional text, privacy policy URL, and support URL
3. Select the build from your TestFlight uploads
4. Click **Submit for Review**

> **Important:** The Mapbox public token is baked in at compile time via `--dart-define-from-file=.env`. If you build or archive from Xcode directly (without the Flutter CLI), the token will be empty and the map will show a black screen. Always use `flutter build ipa` first.

---

# Signing for Google Play

## The upload key

Every Android App Bundle (`.aab`) uploaded to Google Play must be signed with
the **upload key**. Play checks the upload certificate on every upload and
rejects bundles signed with any other key (including the debug key).

Atlix uses **Play App Signing**: Google holds the real app signing key and
re-signs what users download. The upload key only proves an upload came from
us. If the upload key is lost or leaked, it can be reset by contacting Play
Console support with a new upload certificate, but that takes days, and no
updates can ship until it's done. Keep the backups.

## Where the files live

| File | Purpose | In git? |
|---|---|---|
| `android/upload-keystore.jks` | Upload keystore (alias `upload`, RSA 2048, valid 10,000 days) | No, gitignored |
| `android/key.properties` | Keystore path and passwords, read by `android/app/build.gradle.kts` | No, gitignored |

`android/.gitignore` ignores `key.properties`, `upload-keystore.jks`, `*.jks`
and `*.keystore`. Never commit either file. If `android/key.properties` is
missing, release builds fall back to the debug key: fine for local testing,
**not** uploadable to Play.

`android/key.properties` format (placeholders only):

```properties
storePassword=<keystore password>
keyPassword=<key password>
keyAlias=upload
storeFile=../upload-keystore.jks
```

`storeFile` is resolved relative to `android/app/`, so `../upload-keystore.jks`
points at `android/upload-keystore.jks`.

## Backups

Keep both files together in at least two safe places, for example a password
manager entry (passwords plus the `.jks` as an attachment) and an offline copy.
The original backup lives on Mark's home PC in `C:\Users\marku\keys\`
(`atlix-upload.jks` and `atlix-upload-key.properties`). That backup's
`storeFile` is an absolute path; change it to `../upload-keystore.jks` when you
copy it into a repo.

## New machine or CI

- **New machine:** copy the keystore to `android/upload-keystore.jks` and the
  properties file to `android/key.properties`.
- **CI (e.g. Codemagic):** upload the keystore to Codemagic's Android code
  signing, or store it base64-encoded as a secret
  (`base64 -i upload-keystore.jks`, or `certutil -encode` on Windows). In the
  build script, decode it to `android/upload-keystore.jks` and write
  `android/key.properties` from secret environment variables.

## Build

```bash
flutter build appbundle --release --dart-define-from-file=.env
# -> build/app/outputs/bundle/release/app-release.aab
```

Check the signature before uploading:

```bash
keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab
```

## Upload certificate fingerprints

These are public. Play Console shows the same values under
*Setup > App signing > Upload key certificate*.

- SHA-1: `F8:BF:DD:36:F3:36:1C:1D:4B:1D:44:FC:2C:EC:97:91:79:E6:1E:CF`
- SHA-256: `D3:20:18:E3:15:D6:70:C8:5E:88:CA:C8:99:6F:B2:74:5F:8A:49:C7:EE:4B:D9:A5:D5:7A:F3:12:8B:A8:E4:74`
