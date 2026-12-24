# AdScan

AdScan is a standalone SwiftUI iPhone app that scans an IPA file for ad and analytics SDKs and tracker domains. It is a static scanner: it only reads files. It never changes or runs the app. Everything runs on the iPhone. There are no network calls, no accounts and no third-party dependencies.

- Bundle id: `com.frankie.adscan`
- iOS 17 or later, iPhone, SwiftUI
- Download: [AdScan.ipa](https://github.com/batmanut801-sketch/adscan/releases/download/ipa-1/AdScan.ipa) (unsigned, from release `ipa-1`)

## What the app does

1. **Import** — pick an `.ipa` from Files with the document picker, or share an `.ipa` to AdScan from another app. Recent scans are saved on the phone.
2. **Read `Info.plist`** — app name, bundle id, version, build and minimum iOS version.
3. **Read `embedded.mobileprovision`** — profile name, team id, expiry date and entitlements.
4. **Read `PrivacyInfo.xcprivacy`** — collected data types, required-reason APIs, tracking domains and whether tracking is declared.
5. **Read Mach-O binaries** — thin and fat binaries, 32-bit and 64-bit. Lists linked libraries (`LC_LOAD_DYLIB`, `LC_LOAD_WEAK_DYLIB`, `LC_REEXPORT_DYLIB`), and detects FairPlay encryption (`LC_ENCRYPTION_INFO`).
6. **Collect class names** — Objective-C classes from `__objc_classname` and `__objc_classlist`, plus Swift class names from mangled names in strings.
7. **Extract strings** — printable ASCII strings from the main binary and other binaries in the bundle.
8. **Match SDKs** — linked libraries, framework folder names, class names and strings are matched against the bundled `signatures.json` list of 30 known SDKs in five categories: Ads, Analytics, Attribution, Crash, Social. Each match shows its evidence, such as `linked: GoogleMobileAds.framework` or `class: GADBannerView`.
9. **Find domains** — domains are pulled from strings and plists with a domain regex. Apple domains and common CDNs are filtered out. Domains are matched against the bundled `tracker_domains.json` list and labelled with company and category. Other third-party domains are kept in a separate group.

## Report and exports

- Header with app icon, name, bundle id, version, minimum iOS version and a summary line such as `3 ad SDKs, 2 analytics SDKs, 14 tracker domains`.
- SDKs grouped by category with matched evidence.
- Domains grouped by category. Copy one domain, one category list or the whole list.
- Privacy manifest summary, provisioning profile entitlements and linked libraries.
- **Export domains (.txt)** writes known tracker domains (Ads, Analytics, Attribution, Crash, Social) to `On My iPhone > AdScan > adscan-domains-<appname>.txt`, one domain per line. Other third-party domains are not included. The file is ready for AdGuard DNS.
- `On My iPhone > AdScan > adscan-log.txt` records the scan steps and errors. `UIFileSharingEnabled` and `LSSupportsOpeningDocumentsInPlace` keep the folder visible in Files.

## Errors and encrypted apps

- A file that is not a zip, has no `Payload/*.app` folder, or has no readable `Info.plist` shows a clear "not a valid IPA" message.
- If the main binary is encrypted for the App Store (FairPlay), the report says that AdScan cannot read encrypted App Store binaries. It still shows `Info.plist`, provisioning profile, privacy manifest and other resource info.

## Build and release

The single workflow `.github/workflows/build.yml` runs on pushes to `main` and on manual dispatch. It archives the app on `macos-latest` with `xcodebuild` and `CODE_SIGNING_ALLOWED=NO`, packages `Payload` into `AdScan.ipa`, checks the bundle id and bundled data files, and publishes the GitHub release `ipa-1` with tag `ipa-1` and asset `AdScan.ipa`.

## Project layout

- `AdScan/AdScan.xcodeproj` — Xcode project with shared scheme `AdScan`
- `AdScan/AdScan/App` — app entry
- `AdScan/AdScan/Models` — report models
- `AdScan/AdScan/Engine` — zip reader, Mach-O parser, string and domain extractors, signature matcher, scan engine, log
- `AdScan/AdScan/Services` — paths, report store, export
- `AdScan/AdScan/Views` — SwiftUI screens
- `AdScan/AdScan/Resources` — `signatures.json` and `tracker_domains.json`
- `samples/make_icon.py` — generates the app icon with no third-party libraries

## License

MIT. See [LICENSE](LICENSE).

I'm here helping the community and would appreciate your help. Venmo me at [https://venmo.com/u/Frank-Contreras-80](https://venmo.com/u/Frank-Contreras-80)
