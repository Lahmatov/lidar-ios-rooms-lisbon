# App Store preparation

Status of getting ScanSpace ready for App Store / TestFlight. Produced with the project skill
`.claude/skills/app-store-prep` on 2026-12-16; requirements and sources are in
`docs/research/app-store-requirements-2026-12.md`. Apple's rules change: re-run the skill before a submission.

**Not ready to submit.** The Phase 7.2 work compiles and its tests pass in CI (see the phase table in the root
`README.md`), but nothing in it has run on a device. The blockers are the paid developer account, the real privacy
policy URL and the things only the account holder can do.

> **Warning: nothing has run on a device.** CI compiles the Phase 7.2 code and runs its tests, but the consent gate,
> the consent window and the Settings rows are untested on an iPhone. Treat every row below as "written and
> compiled", not "verified", until the device checklist is passed.

## Done in the repository (CI green, not verified on a device)

| Item | Where |
|---|---|
| Privacy manifest (UserDefaults `CA92.1`, file timestamps `C617.1` + `3B52.1`, boot time `35F9.1`, disk space `E174.1` + `85F4.1`, no tracking) | `App/Resources/PrivacyInfo.xcprivacy` |
| Export compliance key (`ITSAppUsesNonExemptEncryption = NO`, HTTPS and Keychain only) | `project.yml` |
| Required device capabilities (`arm64`, `arkit`) | `project.yml` |
| App icon 1024 × 1024 without alpha | `App/Resources/Assets.xcassets/AppIcon.appiconset` |
| Listing drafts, English and Russian, within the field limits | `listing.md`, checked by `scripts/check_store_listing.py` |
| Privacy policy draft (data sent off the device matches the consent window) | `privacy-policy.md` |
| App Review notes template | `review-notes.md` |
| 1. AI data-sharing consent before the first AI request (guideline 5.1.2(i)): consent state, gate in `ClaudeClient`, disclosure text | `Packages/ScanSpaceKit/Sources/ScanSpaceKit/Privacy/` (`AIDataSharingConsent.swift`, `AIConsentGate.swift`, `AIDataSharingDisclosure.swift`); `ClaudeClient.swift`; decision in `docs/adr/0004-ai-data-sharing-consent.md`; window in `App/Features/Privacy/` |
| 2. Withdraw consent in Settings (5.1.1(ii)) | `SettingsViewModel` (`withdrawAIDataSharing()`) in `Packages/ScanSpaceKit/Sources/ScanSpaceKit/Features/`; row in `App/Features/Settings/SettingsPrivacySections.swift` (`AIDataSharingGroup`, shown by `SettingsScreen.swift`); storage in `UserDefaultsSettingsStore` (`settings.aiDataSharingConsent`) |
| 3. Privacy policy link in Settings > About (5.1.1(i)); bundled summary when no URL is set | `AppLinks.swift` (`SCANSPACE_PRIVACY_POLICY_URL` from `Config/Signing.xcconfig`, override in `Config/Local.xcconfig`); `PrivacyNotes.swift`; About screen in `App/Features/Settings/` |
| 4. "Measurements are approximate" note in Settings > About and in the Rooms list | `PrivacyNotes.measurementsAreApproximate`; shown in `App/Features/Settings/` and the Rooms list |
| 5. Optional-AI wording: no locked state without a key, no links to buy a key | Entry-point labels in `App/Features/RoomDetail/RoomDetailLayoutSections.swift` ("AI Assistant") and `App/Features/Catalog/CatalogScreen.swift` ("Add IKEA Product by Link"); key error text `ClaudeError.missingAPIKey` in `ClaudeError.swift` |

## Still to do

- **Device check** of items 1 to 5 (see "7.2 App Store compliance (consent, privacy link, optional AI wording)
  checklist" in the root `README.md`).
- **Phase 10 (backup, AR try-on) needs a device.** The backup round trip through Files and the whole AR try-on are
  unverified; see "Phase 10: backup and AR try-on checklist" in the root `README.md`. Neither needs the paid account to
  test. The privacy policy, review notes and listing text for them are drafts until then, and the screen names in the
  review notes must be checked against the build. TestFlight and submission need the paid account.
- **Catalog product link.** See the open risk below; this is a product decision, not a code item yet.

## Only the account holder can do

- Enrol in the Apple Developer Program (99 USD per year). An individual account shows your legal name as the seller.
  The project is set up for a free Apple ID; after enrolling, set the team and bundle ID in `Config/Local.xcconfig`.
- Choose the final bundle ID and app name (the name "ScanSpace" may be taken; check in App Store Connect).
- **Set the real `SCANSPACE_PRIVACY_POLICY_URL` before archiving** (in `Config/Local.xcconfig`, written as
  `https:/$()/your.site/privacy`). Until then the app shows the bundled summary, which does not satisfy guideline
  5.1.1(i) for a store build.
- Host the privacy policy at that public URL and provide a support URL.
- App Store Connect: privacy label, age rating questionnaire (new questions are mandatory by 2027-01-12),
  EU trader status under the DSA, export compliance, category (suggested: Productivity, secondary Lifestyle), price.
- Screenshots on a real device, at least the 6.3" size (1179 × 2556 or 1206 × 2622); the plan is in `listing.md`.
- A spend-capped API key for the reviewer, pasted only into the Notes field.
- Archive and upload with Xcode 26 or later (iOS 26 SDK). From April 2027 uploads need the iOS 27 SDK.

## Suggested App Store Connect answers

| Question | Answer | Why |
|---|---|---|
| Uses non-exempt encryption | No | Only HTTPS through URLSession and the Keychain |
| Tracking | No | No ads, analytics or third-party SDKs that track |
| Privacy label | "Other User Content", not linked to identity, App Functionality | The floor plan and typed text go to the AI provider. **Decide yourself:** "Data Not Collected" is defensible because the developer never receives anything, but Apple counts data sent to third parties, so the cautious label is safer. Must match `PrivacyInfo.xcprivacy` |
| Age rating | 4+ equivalent; answer the AI question truthfully (the assistant produces text) | No user-generated content shared between users |
| Sign-in required | No | No accounts |

## Open risks

- **Bring-your-own API key.** Review is inconsistent here (guideline 3.1.1). ScanSpace is fully usable without a key,
  which is the strongest position; a rejection is still possible.
- **Catalog product link (product decision pending).** The catalog item detail screen has an "Open on IKEA" link
  (or "Open Product Page" for other items) to the product page the item came from
  (`App/Features/Catalog/FurnitureItemDetailScreen.swift`). It is a physical product, not a digital good, but
  `review-notes.md` used to say the app has no links to buy anything. The review notes now describe the link
  accurately. Decide whether to keep it, reword it, or leave it out of the store build.
- **Third-party names.** "IKEA" and "Claude" appear in the app's UI (catalog, settings, assistant) and in a bundled
  starter catalog. They are kept out of the listing, but a reviewer can object under 4.1(c) / 5.2. Safer for a store
  build: generic wording ("AI assistant", "starter catalog", "add product by link") and no brand in the UI.
- **Product pages read by link.** The legal basis depends on the shop's terms, which were not read (the site is not
  reachable from the build environment). Consider leaving this feature out of the store build.
- **Retro look.** No Microsoft assets are used, and "Windows" is not mentioned in the listing; keep it that way in
  screenshots and text.
- **LiDAR.** There is no device capability key for LiDAR, so the app installs on phones without it. It must explain
  this clearly there instead of failing; the listing says so in the first lines.
- **iOS 27 SDK** (April 2027): `UIDesignRequiresCompatibility` stops working, system bars get the new look. The
  custom navigation bar needs a re-check then.
- **Nothing has run on a device yet** (CI is green). A store submission needs the device checklists passed first.
