# App Review notes (template)

Paste the block below into "Notes" in App Store Connect (limit 4000 bytes). Put the real key **only** there, never in
this repository. Use a separate key with a low spend limit and revoke it after the review.

```
ScanSpace scans rooms and objects with the LiDAR scanner and lets the user plan furniture layouts. All data is stored on the device. There is no account and no login.

HARDWARE
Scanning needs an iPhone with a LiDAR scanner (Pro models). On other devices the app opens, explains that scanning is not available, and the catalog and settings still work. Tested on: {{device, iOS version}}.

HOW TO TEST WITHOUT SCANNING
{{If a sample room is bundled: "Rooms > Sample room". Otherwise: scan any small room, about one minute.}}

OPTIONAL AI FEATURES (not required for the app to be useful)
1) Layout assistant: Rooms > a room > Ask the assistant.
2) Add a furniture product by link: Catalog > + > Add product by link.
Both call a third-party AI service (Anthropic API) directly from the device with a key the user enters in Settings > AI. The app sells nothing, has no in-app purchases, and contains no links to buy anything. Before the first request the app shows what will be sent (floor plan geometry, furniture list, the typed request) and asks for permission; permission can be withdrawn in Settings > AI.

Test key for the review (Settings > AI > API key): {{PASTE SPEND-CAPPED KEY HERE, NOT IN GIT}}

EXTERNAL SERVICES
api.anthropic.com (AI service, only for the two optional features above). No other network use, no analytics, no ads, no tracking.

ENCRYPTION
Only HTTPS through URLSession and the system Keychain.

CONTACT
{{name, email, phone}}
```
