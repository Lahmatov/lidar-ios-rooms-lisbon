---
name: app-store-prep
description: Prepare ScanSpace (or any iOS app in this repo) for TestFlight and the App Store - audit the project against Apple's current requirements, fix what the repository can fix, and keep the listing, privacy and review documents in docs/app-store up to date. Use when the user mentions the App Store, TestFlight, submission, release, review rejection, privacy manifest, screenshots or store listing.
metadata:
  origin: project
---

# App Store preparation

Project skill (not part of the vendored ECC set). It turns "get this ready for the store" into a repeatable audit.

## When to activate

- Before the first TestFlight or App Store upload, and before every release after that.
- After a rejection from App Review.
- When Apple announces a new requirement, or a new Xcode / SDK becomes mandatory.
- When a feature is added that sends data off the device, adds a dependency, or shows third-party names or content.

## Principles

1. **Apple's rules move. Never answer from memory.** Re-read the pages in "Sources to re-check" and compare them with
   `docs/research/app-store-requirements-*.md` (the dated snapshot). If something changed, write a new dated snapshot;
   do not edit the old one.
2. **Split the work by who can do it.** The repository can hold configuration, in-app behaviour and drafts. Everything in
   App Store Connect, every legal choice (trader status, seller name, privacy label answers) and every asset made on a
   device (screenshots, previews) is the user's. Draft it, never claim it is done.
3. **Never commit secrets or personal data.** Review notes need a working API key: keep a placeholder in the repository
   and tell the user to paste the real, spend-capped key into App Store Connect only. No personal email, address or
   phone number in the repository; use placeholders.
4. **Do not break the free Apple ID build.** No capabilities that need the paid program until the user says they have
   enrolled (see CLAUDE.md).
5. **Say what is unverified.** There is no Swift toolchain or device here. A manifest that parses is not a manifest
   that App Store Connect accepted; say which checks only the first upload can make.

## Procedure

### 1. Read the current state

- `project.yml` (Info.plist properties, bundle id, versions, capabilities), `App/Resources/PrivacyInfo.xcprivacy`,
  `App/Resources/Assets.xcassets/AppIcon.appiconset`, `docs/app-store/`, the latest `docs/research/app-store-requirements-*.md`.
- `git log` since the last release tag: new network hosts, new dependencies, new stored data, new third-party names.

### 2. Re-check the sources (web)

Open each page; note the "last updated" date and anything that differs from the snapshot.

| Topic | Page |
|---|---|
| Deadlines: Xcode/SDK floor, new mandatory declarations | developer.apple.com/news/upcoming-requirements |
| Review guidelines (3.1.1, 4.1, 5.1.1, 5.1.2, 5.2, 2.3, 2.5) | developer.apple.com/app-store/review/guidelines |
| Required reason API categories and codes | developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype |
| SDKs that must ship their own manifest | developer.apple.com/support/third-party-SDK-requirements |
| Privacy label definitions | developer.apple.com/app-store/app-privacy-details |
| Screenshot sizes | developer.apple.com/help/app-store-connect/reference/screenshot-specifications |
| Text limits, required URLs | developer.apple.com/help/app-store-connect/reference/platform-version-information |
| Export compliance | developer.apple.com/documentation/security/complying-with-encryption-export-regulations |
| EU trader status | developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements |
| Age rating questions | developer.apple.com/help/app-store-connect/reference/age-ratings-values-and-definitions |

### 3. Audit the repository

Run each check and record pass / fail / cannot check here.

**Build and bundle**
- [ ] CI builds with an Xcode that meets the current floor; the next floor and its date are written in `docs/app-store/README.md`.
- [ ] `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` are set; the build number rises with every upload.
- [ ] `ITSAppUsesNonExemptEncryption` is present and still true to the code (`grep -rn "CryptoKit\|CommonCrypto\|SecKey" App Packages`).
- [ ] `UIRequiredDeviceCapabilities` only lists what the app cannot run without; it was not tightened after a release.
- [ ] App icon: one 1024 x 1024 PNG, no alpha channel (`python3` PNG header: colour type 2), no third-party marks.
- [ ] Every `NS*UsageDescription` the code needs exists and says what the data is used for in plain words.

**Privacy manifest**
- [ ] Re-derive the required-reason API use from the code, not from the old manifest:
      `grep -rnoE "UserDefaults|modificationDate|creationDate|contentModificationDateKey|creationDateKey|attributesOfItem|\.fileSizeKey|volumeAvailableCapacity[A-Za-z]*|systemFreeSize|systemUptime|mach_absolute_time|activeInputModes" App Packages/*/Sources`
- [ ] Each category found is in `PrivacyInfo.xcprivacy` with a reason code that matches how the code uses it; no category is declared that the code does not call.
- [ ] The file parses (`python3 -c "import plistlib;plistlib.load(open('App/Resources/PrivacyInfo.xcprivacy','rb'))"`) and the CI build log shows it copied into the app bundle.
- [ ] `NSPrivacyCollectedDataTypes` matches the privacy label answers in `docs/app-store/README.md`.
- [ ] Each third-party package: on Apple's list? ships its own manifest? calls required-reason APIs?

**Data leaving the device**
- [ ] List every network host (`grep -rnoE "https?://[a-zA-Z0-9./-]+" App Packages/*/Sources | sort -u`). Each one is named in the privacy policy and in the in-app disclosure.
- [ ] Before the first request to a third-party AI service the app shows what is sent and to whom and gets explicit permission (guideline 5.1.2(i)); the permission can be withdrawn in Settings (5.1.1(ii)).
- [ ] The privacy policy is linked inside the app (5.1.1(i)).
- [ ] Nothing secret or personal is logged (`grep -rn "Logger\|print(" App Packages/*/Sources`).

**Review risks**
- [ ] The app is useful with every optional paid or keyed feature turned off; no feature is shown as locked; no link or call to action to buy something outside the app (3.1.1).
- [ ] No third-party trademark in the app name, subtitle, keywords, icon or screenshots (4.1(c), 2.3.7). In-app mentions are factual and minimal.
- [ ] Content from third-party services is only shown where their terms allow it (5.2.2); note where permission is unconfirmed.
- [ ] No accuracy or performance claim that cannot be verified (2.3.1, 2.3.7); measurements are described as approximate in the app.
- [ ] A device without the required hardware gets a clear explanation, not a crash or an empty screen. The same for iPad compatibility mode.
- [ ] Every feature, including ones behind a key, is described in the review notes (2.5.19).

**Listing drafts** (`docs/app-store/listing.md`)
- [ ] Run `python3 scripts/check_store_listing.py`: name 2-30, subtitle <= 30, promotional text <= 170, keywords <= 100 bytes, description <= 4000.
- [ ] Screenshot plan covers the mandatory sizes of the current specification.
- [ ] `review-notes.md` is under 4000 bytes, lists external services and tested devices, and contains only a placeholder for the key.

### 4. Fix and report

- Fix configuration and documents directly. In-app behaviour (consent screens, links, wording) is a code change: plan it,
  write tests first, and send it through the normal review agents.
- Finish with three lists for the user: **done in the repository**, **only you can do** (enrol, App Store Connect
  answers, screenshots on a device, hosting the privacy policy, legal choices), **open risks** with the evidence for each.

## Anti-patterns

- Declaring "ready for submission" from a green CI run. CI proves the app compiles, nothing about review.
- Copying reason codes or guideline numbers from memory or from an old snapshot without opening the page.
- Putting a real API key, a personal address or a phone number into review notes or policy drafts in git.
- Adding trademarked names to keywords to be found in search.
- Tightening `UIRequiredDeviceCapabilities` in an update.
