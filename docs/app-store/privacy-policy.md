# Privacy policy (draft)

> Draft to publish at a public URL (App Store Connect requires a privacy policy URL, and the app must link to it).
> Replace every `{{placeholder}}`. This is not legal advice; have it checked if you distribute commercially.

**ScanSpace privacy policy.** Last updated: {{date}}

## Summary

ScanSpace has no account, no advertising and no analytics. What you scan and plan stays on your iPhone. The app sends
data off the device only when you use the optional AI features, and only after you have agreed. Files leave the device
when you yourself save or share them, for example a backup, an export or a photo.

## Data stored on your device

- Object scans, room scans, floor plans, your furniture catalog, layouts and thumbnails, as files in the app's folder
  (visible in the Files app).
- App settings.
- Your API key for the AI service, in the iOS Keychain. It is never written to files or logs.

Deleting the app deletes all of it, except files you have saved elsewhere. The developer has no copy and no way to
access it.

## Backups you create

A backup, or the export of one scan, is a file you create and store where you choose. It holds your scans, photos, floor
plans, layouts, catalog and, for a full backup, app settings. It is **not encrypted**. It never contains your AI API key
or your AI data-sharing choice. The app never sends it anywhere on its own. A service you save it to handles it under
that service's terms.

## Data sent off the device

Only when you use the AI layout assistant or "add a product by link", and only after you gave permission in the app:

| What is sent | To whom | Why |
|---|---|---|
| Room names and outlines, walls, doors, windows and openings, and the outlines of fixed objects the scan found; your furniture list with names, categories, sizes and prices; the current layout and your layout check settings; the request you type and the earlier messages of that chat | Anthropic, PBC (api.anthropic.com), using your own API key | To produce a layout proposal or a critique |
| The link you paste, or the article number and the product name you type | Anthropic, PBC, whose service opens that one public page when you paste a link | To fill in the product's name and size |

Photos, camera images and 3D scans are never sent. The requests go directly from your iPhone to the AI service; the
developer does not receive them. The AI service handles the data under its own terms and retention rules, which apply
to your API account: {{link to the provider's privacy and data retention pages}}.

You can withdraw permission at any time in Settings > AI > AI data sharing; the AI features then stop working and
nothing more is sent.

## Camera

The camera and LiDAR scanner are used to capture objects and rooms, and to show furniture in your room (AR try-on).
Images are processed on the device. The AR try-on uses the camera live: it stores no images and sends none anywhere,
including to the AI service. A photo of the view is made only when you tap the photo button, and it leaves the app only
when you share it. If you choose "Save Image" there, iOS asks whether ScanSpace may add the photo to your photo
library. The app can only add that photo; it never reads your library.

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
