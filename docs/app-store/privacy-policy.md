# Privacy policy (draft)

> Draft to publish at a public URL (App Store Connect requires a privacy policy URL, and the app must link to it).
> Replace every `{{placeholder}}`. This is not legal advice; have it checked if you distribute commercially.

**ScanSpace privacy policy.** Last updated: {{date}}

## Summary

ScanSpace has no account, no advertising and no analytics. What you scan and plan stays on your iPhone. Data leaves the
device only when you use the optional AI features, and only after you have agreed.

## Data stored on your device

- Object scans, room scans, floor plans, your furniture catalog, layouts and thumbnails, as files in the app's folder
  (visible in the Files app).
- App settings.
- Your API key for the AI service, in the iOS Keychain. It is never written to files or logs.

Deleting the app deletes all of it. The developer has no copy and no way to access it.

## Data sent off the device

Only when you use the AI layout assistant or "add a product by link", and only after you gave permission in the app:

| What is sent | To whom | Why |
|---|---|---|
| The room's floor plan geometry (rooms, walls, doors, windows), your furniture list with sizes, the current layout and the text you type | Anthropic, PBC (api.anthropic.com), using your own API key | To produce a layout proposal or a critique |
| The product link you paste | Anthropic, PBC, whose service opens that one public page | To fill in the product's name and size |

Photos, camera images and 3D scans are never sent. The requests go directly from your iPhone to the AI service; the
developer does not receive them. The AI service handles the data under its own terms and retention rules, which apply
to your API account: {{link to the provider's privacy and data retention pages}}.

You can withdraw permission at any time in Settings, or by deleting the API key; the AI features then stop working and
nothing more is sent.

## Camera

The camera and LiDAR scanner are used to capture objects and rooms. Images are processed on the device.

## Children

The app is not directed at children and collects no personal data from anyone.

## Your rights

Because the developer holds none of your data, there is nothing to export or delete on the developer's side. For data
held by the AI service, use that service's account tools. If you are in the EU you also have the right to complain to
your data protection authority.

## Changes

Changes to this policy are published at this URL with a new date.

## Contact

{{developer or company name}}, {{contact email}}
