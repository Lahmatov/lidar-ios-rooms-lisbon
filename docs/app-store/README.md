# App Store preparation

Status of getting ScanSpace ready for App Store / TestFlight. Produced with the project skill
`.claude/skills/app-store-prep` on 2026-12-16; requirements and sources are in
`docs/research/app-store-requirements-2026-12.md`. Apple's rules change: re-run the skill before a submission.

**Not ready to submit.** The repository side is prepared; the blockers are the paid developer account, the consent
screen in the app and the things only the account holder can do.

## Done in the repository

| Item | Where |
|---|---|
| Privacy manifest (UserDefaults `CA92.1`, file timestamps `C617.1` + `3B52.1`, boot time `35F9.1`, no tracking) | `App/Resources/PrivacyInfo.xcprivacy` |
| Export compliance key (`ITSAppUsesNonExemptEncryption = NO`, HTTPS and Keychain only) | `project.yml` |
| Required device capabilities (`arm64`, `arkit`) | `project.yml` |
| App icon 1024 × 1024 without alpha | `App/Resources/Assets.xcassets/AppIcon.appiconset` |
| Listing drafts, English and Russian, within the field limits | `listing.md`, checked by `scripts/check_store_listing.py` |
| Privacy policy draft | `privacy-policy.md` |
| App Review notes template | `review-notes.md` |

## Still to do in the app (code, not started)

1. **Consent before the first AI request** (guideline 5.1.2(i)): one screen that names the AI provider and lists what
   is sent (floor plan geometry, furniture list, typed text; for link import, the link). Must be shown before the
   layout assistant and before "add product by link".
2. **Withdraw consent** in Settings (5.1.1(ii)).
3. **Privacy policy link inside the app** (5.1.1(i)), Settings → About.
4. **"Measurements are approximate" note** near dimensions and in About.
5. The assistant must read as optional: no "locked" wording without a key, no links to buy a key or anything else.

`review-notes.md` and `privacy-policy.md` already describe items 1–3 as existing. Do not submit before they do.

## Only the account holder can do

- Enrol in the Apple Developer Program (99 USD per year). An individual account shows your legal name as the seller.
  The project is set up for a free Apple ID; after enrolling, set the team and bundle ID in `Config/Local.xcconfig`.
- Choose the final bundle ID and app name (the name "ScanSpace" may be taken; check in App Store Connect).
- Host the privacy policy at a public URL and provide a support URL.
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
- **Nothing has run on a device yet.** A store submission needs the device checklists passed first.
