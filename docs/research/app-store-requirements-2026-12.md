# ScanSpace App Store readiness: requirements in force, December 2026

Sources read on 2026-12-16. Confidence labels: **P** = confirmed from an Apple (or other first-party) page I read; **S** = secondary only (forum, press, search summary); **NC** = not confirmed.

Six things matter most:
- **BYO-key is the largest review risk.** A free BYO-key AI client was rejected three times in Oct–Nov 2026 under 3.1.1 (developer's account, no Apple reply).
- **The Xcode/SDK floor moves in April 2027.** Uploads need Xcode 26 / iOS 26 SDK today and the iOS 27 SDK from April 2027 (no day given).
- **The iOS 27 SDK ends the Liquid Glass opt-out.** `UIDesignRequiresCompatibility` is ignored once you build against it, which bears directly on the retro UI.
- **iPhone Duo screenshots become required in April 2027** for apps on the iOS 27.1 SDK or later.
- **Guideline 5.1.2(i) now names third-party AI explicitly** and requires explicit permission before sharing personal data with it.
- **Two things I could not read:** ikea.com is blocked in this session (terms unread), and GLTFKit2's full file tree was not accessible.

## 1. Distributing at all

| Requirement | What it means for ScanSpace | Source | Conf. |
|---|---|---|---|
| Apple Developer Program: "99 USD per membership year, or in local currency where available." | Mandatory for TestFlight and the App Store. | https://developer.apple.com/programs/whats-included/ | P |
| Individual enrolment: Apple Account with 2FA, legal age, legal name. "Your name will be displayed as the seller name of your apps on the App Store." | A sole developer's personal legal name is public as seller. | https://developer.apple.com/programs/enroll/ | P |
| Organisation enrolment: legal entity (no DBAs or trade names), D-U-N-S Number, domain email, public website; organisation name is the seller. | Only relevant if you want a company name as seller. | same | P |
| Free "Personal Team" limits: "up to 10 App IDs, which expire after 7 days", "up to 3 devices, which expire after 7 days", "up to 3 apps per device". Capabilities and distribution need membership. | Current state. After enrolling you get Certificates, Identifiers & Profiles and App Store Connect. | https://developer.apple.com/support/compare-memberships/ | P |
| Bundle ID "must match the bundle ID you set in the Xcode project" and "You can't change this property after you upload a build." | Pick the final bundle ID before the first upload. Whether the ID used under the free Personal Team can be carried over is NC. | https://developer.apple.com/help/app-store-connect/reference/app-information/ | P |
| TestFlight: internal "up to 100 App Store Connect users"; external "up to 10,000 people"; "You can test a build for up to 90 days." | External testing triggers review of the first build added to a group; later builds "may not require a full review". | https://developer.apple.com/help/app-store-connect/test-a-beta-version/testflight-overview/ | P |

I did not read an Apple page on signing-certificate changes when moving from a free Apple ID.

## 2. Build requirements

| Requirement | What it means | Source | Conf. |
|---|---|---|---|
| "Since April 28, 2026: Apps uploaded to App Store Connect must be built with Xcode 26 or later using an SDK for iOS 26…" | In force now. | https://developer.apple.com/news/upcoming-requirements/ | P |
| "Since September 9, 2026: iOS and iPadOS apps uploaded to App Store Connect must target iOS 13 or later." | iOS 18 minimum is fine. | same | P |
| "Starting April 2027… iOS and iPadOS apps must be built with the iOS & iPadOS 27 SDK or later, and target iOS 15 or later". | Plan CI on Xcode 27 before April 2027. No exact day is published. | https://developer.apple.com/app-store/submissions/ and https://developer.apple.com/news?id=k1mtkt1k | P |
| Apple engineer, June 2026: "The `UIDesignRequiresCompatibility` Info.plist opt-out flag will no longer be honored on iOS 27 once an app is built against iOS 27." | Any standard system chrome (navigation bars, sheets, alerts, tab bars) gets Liquid Glass on the 27 SDK. The fully custom-drawn parts should be unaffected, but test this. | https://developer.apple.com/forums/thread/832710 | P (forum answer by Apple staff; release notes not read) |
| Apple DTS quoting docs: from iOS 27, "apps built with the latest SDK must adopt the scene-based life cycle or they fail to launch." | A SwiftUI `App`/`WindowGroup` app is probably already compliant; the thread does not say so. | https://developer.apple.com/forums/thread/844695 | S / NC for SwiftUI |
| iPhone Duo: "Recompile existing apps with Xcode 27.1, which adds development support for iPhone Duo." | Check the layout on the foldable in Xcode 27.1's Device Hub. | https://developer.apple.com/news/?id=kkphp5qo | P |

## 3. Privacy manifest (PrivacyInfo.xcprivacy)

**When required (P):** "Starting May 1, 2024, apps that don't describe their use of required reason API in their privacy manifest file aren't accepted by App Store Connect." The app's own code is declared in the app's manifest; SDK code in the SDK's manifest. The file goes at the bundle root. Invalid manifests are rejected.
- https://developer.apple.com/documentation/bundleresources/describing-use-of-required-reason-api
- https://developer.apple.com/documentation/bundleresources/adding-a-privacy-manifest-to-your-app-or-third-party-sdk

**Categories and fitting reason codes (P)**, from https://developer.apple.com/documentation/bundleresources/app-privacy-configuration/nsprivacyaccessedapitypes/nsprivacyaccessedapitype :

| Category key | APIs covered | Code that fits ScanSpace | Other codes |
|---|---|---|---|
| `NSPrivacyAccessedAPICategoryUserDefaults` | `UserDefaults` | **`CA92.1`**: "read and write information that is only accessible to the app itself" | `1C8F.1` (App Group, not applicable); `C56D.1` (SDK wrapper); `AC6B.1` (MDM) |
| `NSPrivacyAccessedAPICategoryFileTimestamp` | `creationDate`, `modificationDate`, `fileModificationDate`, `contentModificationDateKey`, `creationDateKey`, `stat`/`fstat`/`lstat`/`fstatat`, `getattrlist*` | **`C617.1`**: "timestamps, size, or other metadata of files inside the app container". Add **`DDA9.1`** if you show dates to the user. | `3B52.1` (user-granted files via document picker, add if you read metadata of imported files); `0A2A.1` (SDK only) |
| `NSPrivacyAccessedAPICategoryDiskSpace` | `volumeAvailableCapacityKey`, `…ForImportantUsageKey`, `…ForOpportunisticUsageKey`, `volumeTotalCapacityKey`, `systemFreeSize`, `systemSize`, `statfs`/`statvfs`/`fstatfs`/`fstatvfs` | **`E174.1`**: check for sufficient space before writing; "The app must behave differently based on disk space in a way that is observable to users." **`85F4.1`** if you display free space. | `7D9E.1` (bug report); `B728.1` (health research) |
| `NSPrivacyAccessedAPICategorySystemBootTime` | `systemUptime`, `mach_absolute_time()` | **`35F9.1`**: "measure the amount of time that has elapsed between events that occurred within the app" (fits `PerformanceRecording`) | `8FFB.1`; `3D61.1` |

- Declare only categories the code actually calls; I did not audit the code.
- The manifest also carries `NSPrivacyTracking` (false), `NSPrivacyTrackingDomains` and `NSPrivacyCollectedDataTypes`, which should match the nutrition label. Source: https://developer.apple.com/documentation/bundleresources/privacy-manifest-files (P)

**GLTFKit2:**
- It is not on Apple's list of SDKs that require a manifest and signature. (P) https://developer.apple.com/support/third-party-SDK-requirements/
- Apple's rule for unlisted SDKs: "include a privacy manifest file in your third-party SDK if it uses a required reasons API, collects data…". If GLTFKit2 or its bundled `ktx.xcframework` calls `stat`/`fstat`, the declaration belongs in the SDK's manifest, not yours.
- The repo's top level shows no `PrivacyInfo.xcprivacy`; the listing was partial and code search needs a login. Licence is MIT. https://github.com/warrenm/GLTFKit2 (NC for the full tree)
- Whether App Store Connect flags a missing manifest for an unlisted SDK is NC. The first TestFlight upload will show it, since Apple emails about missing reasons.

## 4. Privacy nutrition label and third-party AI

**Apple's definitions (P)**, https://developer.apple.com/app-store/app-privacy-details/ :
- "'Collect' refers to transmitting data off the device in a way that allows you and/or your third-party partners to access it for a period longer than what is necessary to service the transmitted request in real time."
- "'Third-party partners' refers to analytics tools, advertising networks, third-party SDKs, or other external vendors whose code you've added to your app."
- "Data that is processed only on device is not 'collected' and does not need to be disclosed."
- "if data is sent to your servers then immediately discarded after servicing the request, you do not need to disclose this".
- Free-form text: "Mark 'Other User Content' to represent generic free form text fields".
- "Privacy Policy (Required): The URL to your publicly accessible privacy policy."

**What this means for ScanSpace:**
- Scans, rooms and furniture kept on device are not collected.
- The Claude call is not addressed by any Apple text I found. You never have access to the data, and Anthropic's code is not in the app, so the literal "third-party partner" definition is not met. That supports "Data Not Collected".
- Anthropic does retain API content in some cases. Its docs say content "is not retained by default; the exception is Covered Models, which require 30-day retention", and the data-controls page describes 30-day retention when retention is on. https://platform.claude.com/docs/en/manage-claude/api-and-data-retention (S; search summary, page not opened)
- The cautious answer is to declare **User Content → Other User Content**, purpose **App Functionality**, **not linked** to identity, **not used for tracking**. Apple notes that data is not linked only if no direct identifiers are attached; the API key identifies the key holder's Anthropic account to Anthropic, not to you. Which answer App Review expects is NC.
- The optional-disclosure exemption does not clearly apply: it requires, among other things, that "the user's name or account name is prominently displayed in the submission form".

**Guideline 5.1.2(i), current text (P):** "You must clearly disclose where personal data will be shared with third parties, including with third-party AI, and obtain explicit permission before doing so."
- Show a one-time consent screen before the first Claude request. It should name Anthropic and list what is sent: floor plan geometry, furniture list, the text prompt.
- Add a persistent way to revoke; 5.1.1(ii) requires "an easily accessible and understandable way to withdraw consent". Deleting the key would serve.
- Apply the same disclosure to the IKEA URL fetch.

**Guideline 5.1.1(i) (P):** "All apps must include a link to their privacy policy in the App Store Connect metadata field and within the app in an easily accessible manner."
- A privacy policy URL and an in-app link are mandatory even with no collection. The policy must cover retention, deletion and third parties.
- Source for both guidelines: https://developer.apple.com/app-store/review/guidelines/ (last updated October 16, 2026)

## 5. App Review Guideline risks

All quotes from https://developer.apple.com/app-store/review/guidelines/ (P) unless noted.

**(a) BYO API key: high risk**
- 3.1.1: "Apps may not use their own mechanisms to unlock content or functionality, such as license keys, augmented reality markers, QR codes, cryptocurrencies and cryptocurrency wallets, etc."
- The phrase "API key" does not appear in the guidelines.
- Enforcement evidence (S, developer's account, no Apple reply): a free BYO-key client was rejected on Oct 31, Nov 2 and Nov 6, 2026. The quoted reviewer text: "the app uses API keys to unlock or enable paid functionality, but some of these API keys are not available for purchase via In-App Purchase in this or the associated apps by the API provider on the App Store." Appeals were unanswered. The same poster lists live BYO-key apps (OpenCat, Pal Chat and others), so enforcement is inconsistent. https://developer.apple.com/forums/thread/856121
- An earlier thread reports the same wording; I could not read it (HTTP 429). https://developer.apple.com/forums/thread/763884
- That rejected app was a pure AI client. ScanSpace's core (scanning, floor plan, furniture placement) works with no key, which is a stronger position. Keep the assistant visibly optional, never show it as "locked", and include no purchase links or calls to action to buy API credit.
- 3.1.3 exceptions (reader, multiplatform, enterprise, free stand-alone companion for "VoIP, Cloud Storage, Email Services, or Web Hosting") do not obviously cover an AI API key.
- 4.2: "If your App doesn't provide some sort of lasting entertainment value or adequate utility, it may not be accepted." Low risk, since the app is useful without the key.
- 4.2.1: "Apps using ARKit should provide rich and integrated augmented reality experiences; merely dropping a model into an AR view or replaying animation is not enough." Low risk.
- 2.1(a) and "Before You Submit": "Provide App Review with full access to your app… plus any other hardware or resources that might be needed to review your app (such as login credentials or a sample QR code)."
- App Review Help asks you to list "External services and platforms… (for example, data providers, authentication services, payment processors, or AI services)" and "Devices and OS versions tested". Notes field limit is 4000 bytes. https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review (P)
- Put a working, spend-capped Anthropic key and step-by-step instructions in the review notes. Consider a built-in sample response so the feature is reviewable without a key. Demo mode is described for apps with sensitive data or in regulated industries; whether it is accepted for a BYO-key feature is NC.
- "Required hardware: Apps with required hardware must provide a video…" reads as being about external accessories. Whether a LiDAR-only app needs one is NC; a short video of scanning on a device would still help.
- 2.5.19 (new, Oct 2026): "Don't include any hidden, dormant, or undocumented features in your app". Describe the assistant and the IKEA fetch in the notes even though they sit behind a key.

**(b) AI-generated content**
- No dedicated generative-AI guideline exists. The mentions are 1.2 (which now lists "AI content creation apps" among user-generated-content apps), 4.7 ("chatbots") and 5.1.2(i).
- 1.2's filter/report/block/contact requirements target apps where users create and share content. A private layout assistant with no sharing is arguably outside, but 1.2 was widened in October 2026. Applicability is NC.
- Anthropic's usage policy requires consumer-facing chat products to "disclose to users that they are interacting with AI rather than a human"; "Users do not need to identify Anthropic, Claude, or the model used." https://www.anthropic.com/legal/aup (P)

**(c) Intellectual property**
- 5.2.1: "Don't use protected third-party material such as trademarks, copyrighted works, or patented ideas in your app without permission".
- 5.2.2: "If your app uses, accesses, monetizes access to, or displays content from a third-party service, ensure that you are specifically permitted to do so under the service's terms of use. Authorization must be provided upon request."
- 4.1(c): "You cannot use another developer's icon, brand, or product name in your app's icon or name, without approval from the developer."
- 2.3.7: "don't try to pack any of your metadata with trademarked terms, popular app names".
- 2.3.10: "don't include names, icons, or imagery of other mobile platforms or alternative app marketplaces in your app or metadata".
- App Review Help on 4.1: "Don't include references to popular app names or trademarked terms in any metadata field." and "Don't copy the look and feel of other apps." https://developer.apple.com/help/app-review/guideline-reference/4-1-prevent-copycat-rejection (P)
- **Names:** keep "IKEA" and "Claude" out of the app name, subtitle, keywords and icon. A factual in-app label such as "Anthropic API key" is lower risk. Description mentions are a grey area given the "any metadata field" wording.
- **Anthropic:** "You may only use our trademarks as specifically permitted by us and only in materials we approve beforehand." and no implied endorsement. No Claude logo. https://www.anthropic.com/legal/trademark-guidelines (P)
- **IKEA fetch:** this is the weakest point under 5.2.2. I could not read ikea.com (blocked here). Search summaries of other country sites indicate IKEA's terms reserve the trademark and restrict copying and data collection (S). Apple may ask for authorisation: "Trademark or rights documentation, such as a signed contract, or email correspondence showing you have permission." Do not show IKEA product images or names in screenshots.
- **Windows 98 look:** the 4.1 wording targets copying other apps; nothing in the guidelines addresses a retro desktop-OS style. Microsoft's guidelines require a licence for "any Windows logo, symbol or icon" and list "trade dress" among brand assets (S, search summary). Whether a logo-free Win98-style theme counts is NC.
- 2.3.10 is about other mobile platforms; Windows 98 is not one. Still avoid the words "Windows", "Win98" and "Microsoft" in metadata and screenshots.
- 5.2.5 concerns imitating Apple interfaces and does not apply.

**(d) Device capability**
- 2.5.1: "Apps should use APIs and frameworks for their intended purposes and indicate that integration in their app description."
- `UIRequiredDeviceCapabilities` has no LiDAR or scene-depth key. Relevant existing keys: `arkit` ("Support for ARKit"), `iphone-ipad-minimum-performance-a12`, `arm64`. https://developer.apple.com/documentation/bundleresources/information-property-list/uirequireddevicecapabilities (P)
- "Specify only the features that your app absolutely requires." and "For app updates, you can only maintain or relax capability requirements."
- LiDAR cannot be enforced by the store. Non-Pro iPhones will be able to install the app, so it needs a clear runtime "LiDAR required" screen and a statement in the description (2.3.1 misleading-marketing risk otherwise). Set `arkit` in the first release if at all; it cannot be added later.
- 2.4.1: "iPhone apps should run on iPad whenever possible." This is "should"; an iPhone-only target still runs on iPad in compatibility mode and may be reviewed there. The rejected app in the forum thread was reviewed on an iPad. Check that the app does not crash on iPad.

**(e) Login rules**
- 4.8 applies only to apps "that use a third-party or social login service… to set up or authenticate the user's primary account". ScanSpace has no account, so 4.8 and the account-deletion rule do not apply. Pasting an API key is not a login service under that text.
- 5.1.1(v): "If your app doesn't include significant account-based features, let people use it without a login." Satisfied.

**(f) Measurement accuracy**
- 1.4.1's accuracy language covers medical and health measurements only.
- The relevant rules are 2.3.1(a) ("marketing your app in a misleading way… is grounds for removal") and 2.3.7 (subtitles must not "make unverifiable product claims").
- Avoid precision claims such as "accurate to 1 cm". Add an in-app note that measurements are approximate.

## 6. Export compliance

| Requirement | What it means | Source | Conf. |
|---|---|---|---|
| "Set the value to `NO` if your app—including any third-party libraries it links against—doesn't use encryption, or if it only uses forms of encryption that are exempt from export compliance documentation requirements." | Set `ITSAppUsesNonExemptEncryption` = `NO` in Info.plist (XcodeGen `info.properties`). This skips the per-upload question. | https://developer.apple.com/documentation/security/complying-with-encryption-export-regulations | P |
| "Typically, the use of encryption that's built into the operating system—for example, when your app makes HTTPS connections using URLSession—is exempt from export documentation upload requirements". | HTTPS via URLSession fits. Keychain is not named on the page, but it is OS-provided. Confirm GLTFKit2 and libktx contain no cryptography of their own (expected none; not verified). | same | P / NC for Keychain wording |
| "If your app uses exempt forms of encryption, you might alternatively be required to submit a year-end self-classification report to the U.S. government." | Whether an HTTPS-only app must file is NC. | same | P (text) |
| France: "The main items of control for France are Secure Storage, Secure Communications, and Security Anti-Virus applications." | Whether this applies to an app using only OS encryption is not stated. | https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/ | P (text) / NC |

## 7. Store listing assets

**Screenshots (P)**, https://developer.apple.com/help/app-store-connect/reference/screenshot-specifications/ :
- The only mandatory iPhone size is **iPhone with Dynamic Island (medium display)**: "at least one iPhone screenshot". Accepted sizes: **1179 × 2556** or **1206 × 2622** portrait (2556 × 1179 or 2622 × 1206 landscape).
- iPhone with Face ID (large display), 1284 × 2778 or 1242 × 2688: "Required if app runs on iPhone and screenshots for iPhone with Dynamic Island (large display) aren't provided". The same row says scaled Dynamic Island (large) screenshots are used otherwise, so the two statements conflict. The safest set is both the medium size and a large size.
- Optional, scaled if absent: Dynamic Island large (1260 × 2736, 1290 × 2796, 1320 × 2868), Face ID medium (1170 × 2532, 1125 × 2436, 1080 × 2340), and the Home Button sizes.
- **iPhone Duo:** outer 1398 × 2034, inner 2007 × 2853. "Starting in April 2027, screenshots will be required for any app using the iOS 27.1 SDK or later."
- 1 to 10 per size; `.jpeg`, `.jpg` or `.png`; no alpha.
- 2.3.3: screenshots "should show the app in use, and not merely the title art, login page, or splash screen". The majority must show the real UI. https://developer.apple.com/help/app-review/guideline-reference/2-3-3-screenshots
- New in October 2026: optional product page header and search-result creative assets, governed by new guideline 2.3.14. https://developer.apple.com/news/?id=ljpl7kyn

**App icon:**
- The icon comes from the build, not a separate upload. "iOS, iPadOS, tvOS, and watchOS apps can auto-generate all icon variations from a single 1024×1024 pixel image." https://developer.apple.com/documentation/xcode/configuring-your-app-icon (P)
- A flat PNG is still accepted: "you can provide icons in one of two formats: nonlayered bitmap images (such as PNG) or layered Icon Composer files… If you provide a bitmap image instead, the system attempts to segment your icon". https://developer.apple.com/design/human-interface-guidelines/app-icons (P)
- Automatic segmentation may distort a pixel-art icon. An Icon Composer `.icon` file gives control and is optional.
- Provide square, unmasked art. "avoid replicating UI components" is design guidance.
- The "no alpha channel" rule for the 1024 px marketing icon was not found in the pages I read. NC.

**App previews (optional) (P):** up to 3 per device size and language; 15–30 seconds; 500 MB maximum; H.264 or ProRes 422 HQ; 886 × 1920 for Face ID and Dynamic Island iPhones. https://developer.apple.com/help/app-store-connect/reference/app-preview-specifications/

**Text limits (P):**
- Name 2–30 characters; subtitle 30. https://developer.apple.com/help/app-store-connect/reference/app-information/
- Promotional text 170; description 4000 (required); keywords 100 bytes (required); what's new 4000 (required from the second version); review notes 4000 bytes. https://developer.apple.com/help/app-store-connect/reference/platform-version-information/

**URLs and other fields (P):**
- Privacy Policy URL: "Required for iOS and macOS apps."
- Support URL: "This property is required".
- Marketing URL: optional.
- Copyright: required.
- Age rating: required.

**Age rating (P):**
- The system was replaced in 2025–26 with tiers 4+, 9+, 13+, 16+ and 18+. https://developer.apple.com/help/app-store-connect/reference/age-ratings-values-and-definitions/
- From November 16, 2026 the questionnaire adds "Shared Location" and "Dating and Relationships". "All apps must have these declarations completed by January 12, 2027." Both are "no" for ScanSpace. https://developer.apple.com/news/?id=yxkh08us
- "Unrestricted Web Access" ("Users can navigate to any webpage within the app or freely browse the web") gives 16+. The IKEA fetch is not browsing, so answer "no" provided no in-app browser exists.
- No AI-assistant question exists. Expected rating is 4+; this is my inference.

**Accessibility Nutrition Labels (P):** still voluntary. "providing these labels will be voluntary to start… over time, you'll be required to share accessibility support details". No date is given. To claim a feature, "users must be able to complete all of the common tasks of your app using that feature." With a forced light palette you cannot claim Dark Interface. https://developer.apple.com/help/app-store-connect/manage-app-accessibility/overview-of-accessibility-nutrition-labels/

## 8. EU specifics

| Requirement | What it means for a sole developer | Source | Conf. |
|---|---|---|---|
| "Even if you don't distribute apps in the EU, you'll still need to declare a trader status." Since February 17, 2025, apps without a trader status are removed from the EU App Store. | The declaration is mandatory before submitting. | https://developer.apple.com/help/app-store-connect/manage-compliance-information/manage-european-union-digital-services-act-trader-requirements/ and https://developer.apple.com/news/upcoming-requirements/ | P |
| Trader factors: revenue from the app, commercial practices, VAT registration, acting in a professional capacity. "You're unlikely to be a trader… if you're acting 'for purposes which are outside your trade, business, craft, or profession.'" | A free, ad-free hobby app with no revenue points toward non-trader. This is your own legal assessment; "Apple can't determine whether you're a trader." | same | P |
| If trader (individual): "Address or P.O. Box, Phone number, Email address", published on the product page in all 27 EU states, verified with a document. | A trader's contact details become public; a P.O. Box is allowed with proof of association. | same | P |
| If non-trader: "consumers in the EU will be informed that consumer rights stemming from applicable consumer protection laws won't apply". | No contact details are published. | same | P |
| Unified EU terms from October 1, 2026 (ADPLA Attachment 14): commission on digital goods; the Core Technology Commission applies to distribution outside the App Store. | No fee is listed for a free App Store app without digital sales. This is inferred from a summary page; the attachment itself was not read. | https://developer.apple.com/support/apps-in-the-eu/ | P (summary) / NC (attachment) |

Not confirmed for Portugal: any Portugal-specific Apple requirement (none found), tax and banking forms (needed only for paid apps or IAP; not researched), and European Accessibility Act obligations (no Apple page found). GDPR applies to the privacy policy irrespective of Apple.

## 9. Other items new in 2026

- **US state age-assurance laws.** Texas SB 2420 has applied to new Apple Accounts since June 4, 2026, Utah since May 6, 2026 and Louisiana since July 1, 2026. Apple: "In regions where legally required, you need to check the age of the people using your app with the Declared Age Range API." Apple does not say whether a 4+ app with no account must implement anything. https://developer.apple.com/support/age-assurance/ (P for the text; dates from a search summary of Apple news, S; applicability NC)
- **Guideline 2.3.14** (creative assets): relevant only if you use the new header assets. (P)
- **Updated Program License Agreement**, October 13, 2026: must be accepted in the account. Contents not read. https://developer.apple.com/news/?id=17mwd36z (headline only, NC)

## Open questions

1. Will App Review accept an optional BYO-key AI feature in an otherwise functional app? No Apple statement exists; the only 2026 evidence is one unanswered developer thread. A pre-submission App Review appointment could settle this: https://developer.apple.com/help/app-review/before-submitting-for-review/app-review-appointment
2. IKEA terms of use for the Portuguese site were not read; www.ikea.com must be allowed in this session's network settings. Whether fetching one user-pasted product URL is permitted, and whether Apple will ask for authorisation under 5.2.2, is unresolved.
3. Does GLTFKit2 or its bundled libktx call required-reason APIs, and does it ship a manifest? The first TestFlight upload will answer it.
4. Nutrition label: "Data Not Collected" or "Other User Content, not linked" for the BYO-key Claude call. Related: Anthropic's exact retention for the model ScanSpace uses was not read from the primary page.
5. Exact April 2027 day for the iOS 27 SDK requirement, and whether the scene-lifecycle rule affects a SwiftUI `App`.
6. Whether a logo-free Windows 98-style interface raises a trade-dress or 4.1 look-and-feel objection.
7. Whether the 1024 px icon must have no alpha channel.
8. Whether a year-end encryption self-classification report or a French declaration is needed for an HTTPS-only app.
9. Whether US age-assurance laws oblige a 4+ no-account app to call the Declared Age Range API.
10. Whether the 1.2 user-generated-content safeguards apply to a private AI assistant.
11. Whether the free-Apple-ID bundle identifier can be reused after enrolling, and whether a paid-team signing change affects existing Keychain items or on-device data.
12. Portugal-specific tax and legal obligations, and European Accessibility Act applicability.
