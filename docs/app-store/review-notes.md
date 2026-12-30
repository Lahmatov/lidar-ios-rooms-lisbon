# App Review notes (template)

Paste the block below into "Notes" in App Store Connect (limit 4000 bytes). Put the real key **only** there, never in
this repository. Use a separate key with a low spend limit and revoke it after the review.

The labels in the block were checked against the code (`SettingsTab`, `RoomLayoutGroup`, `CatalogScreen`). The
consent window and the privacy link are not yet verified on a device; re-check the paths on a real build before
submitting.

```
ScanSpace scans rooms and objects with the LiDAR scanner and lets the user plan furniture layouts. All data is stored on the device. There is no account and no login.

HARDWARE
Scanning needs an iPhone with a LiDAR scanner (Pro models). On other devices the app opens, explains that scanning is not available, and the catalog and settings still work. Tested on: {{device, iOS version}}.

HOW TO TEST WITHOUT SCANNING
{{If a sample room is bundled: "Rooms > Sample room". Otherwise: scan any small room, about one minute.}}

BACKUP (no account needed)
Settings > Backup: "Back up…" writes one ZIP file that you save with the system file exporter or share sheet; "Import" reads it back.

AR TRY-ON (needs a real device, not the Simulator)
Rooms > a room > Try in AR. "Place an item" needs any scanned room with an item in its layout: point at the floor and tap. "Whole layout" aligns a plan with a real room by marking two corners, so it needs a scan of the room you are in. Camera frames stay on the device.
The existing camera permission text is now: "ScanSpace uses the camera and LiDAR scanner to capture 3D models of objects, to scan rooms and to show furniture in your room."
One new permission, add-only access to the photo library, is asked only if the user takes a photo of the AR view and chooses "Save Image" in the share sheet. Its text: "ScanSpace saves a photo of your furniture preview to your photo library only when you choose Save Image." The app never reads the photo library.

OPTIONAL AI FEATURES (not required for the app to be useful)
1) Layout assistant: Rooms > a room > AI Assistant.
2) Add a furniture product by link: Catalog > + > Add IKEA Product by Link.
Both need a key the user enters in Settings > AI > Claude API key. Both call a third-party AI service (Anthropic) directly from the device. Before the first request, a window names Anthropic, lists what is sent for each feature, and offers "Allow" and "Not now". Nothing is sent unless the user allows it. Permission can be withdrawn in Settings > AI > AI data sharing > Withdraw Permission. Privacy policy: Settings > About > Privacy.
The app sells nothing and has no in-app purchases. It contains no links to buy API keys, subscriptions or digital goods. A catalog item the user added by link can open that product's own web page.

Test key for the review (Settings > AI > Claude API key): {{PASTE SPEND-CAPPED KEY HERE, NOT IN GIT}}

EXTERNAL SERVICES
api.anthropic.com (AI service, only for the two optional features above). For the link import, the AI service opens the one product page the user pasted. The catalog link opens a page in the browser only when the user taps it. No other network use, no analytics, no ads, no tracking.

ENCRYPTION
Only HTTPS through URLSession and the system Keychain.

CONTACT
{{name, email, phone}}
```
