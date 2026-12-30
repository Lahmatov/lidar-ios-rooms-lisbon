# 0007. Backup as a stored-only ZIP with a manifest; imports are staged, journaled and renamed into place

- Status: Accepted (Phase 10)
- Date: 2026-12-30

## Context

With a free Apple ID there is no iCloud, the app expires after seven days, and deleting it deletes every scan. Phase 10
adds "Back up…" (one file with everything), "Export this scan" and "Import". The file is saved and picked through the
system file exporter, importer or share sheet. Questions that had to be settled before the work could be split:

1. Which container. No third-party dependency is allowed, the data can be several GB (photos of object scans), and
   the user should be able to look inside on a Mac.
2. What is in a backup and what never is.
3. How an archive is checked. A picked file is hostile input: it can come from anywhere.
4. What "Merge" and "Replace all" mean when the same scan exists on both sides.
5. How an import can fail or be killed at any point without damaging the data that is already there.

## Decision

1. **A ZIP file in which every entry is stored (method 0), written and read by our own code**
   (`StoredZipWriter`, `StoredZipReader` behind `ZipArchiveWriting` / `ZipArchiveReading`). A Mac opens it with a
   double click. Files are streamed in chunks of `BackupLimits.chunkBytes` (1 MiB), so memory use does not grow with
   the archive. The writer patches each local header after the data, so no data descriptors are needed. ZIP64
   records are written and read for what really overflows: offsets beyond 4 GiB and more than 65,535 entries. A
   single file of 4 GiB or more is refused with a clear message (`BackupError.fileTooLarge`); no file the app makes
   comes near that.
2. **`manifest.json` is the last entry** (`BackupManifest`): format version, app version, date, scope and for every
   other entry its path, size, SHA-256 and modification date. It is last because the checksums are made while the
   files stream into the archive, so every file is read once. The manifest holds nothing about the device or the
   user beyond their own content.
3. **SHA-256 from CryptoKit, CRC-32 from our own table.** ZIP needs CRC-32 per entry. The manifest adds SHA-256
   because a backup is often the only copy of several GB that travel through cloud folders and USB sticks, and 32
   bits are few for that. CryptoKit is a system framework on both package platforms, is hardware accelerated, and is
   imported in exactly one file (`Backup/Zip/BackupChecksum.swift`). The checksum detects damage; it does not prove
   who made the archive, and nothing treats it as a signature.
4. **Content** (`BackupContentRules`, `BackupArchivePath`): `Objects/<UUID>/…` and `Rooms/<UUID>/…` with every
   regular file of the scan folder (plan, layouts, the hidden layout draft, finishes, plan edit, models, photos,
   exports), `Catalog/catalog.json` with `Catalog/<UUID>/model.usdz` and `thumbnail.jpg`, and, in a whole backup,
   `settings.json` (`BackupSettingsSnapshot`: unit, graphics quality, layout checks, editor snapping, a custom AI
   model name). Left out: Object Capture's `Checkpoint/` (a resume cache), in-progress `*.partial.usdz`, other
   hidden files, anything that is not a regular file. "Export this scan" holds one scan and, for a room, the user's
   catalog items its layouts use, and never settings.
5. **The Claude API key and the AI consent are never in a backup, by construction.** The exporter is given no
   `SecretStore`. The consent is not a field of `AppSettings` (ADR 0004) and `BackupSettingsSnapshot` has none, so an
   import can neither grant nor withdraw consent. A test searches a finished archive for both. The screen says so.
6. **Only archives this app wrote are accepted, and every rule is a refusal of the whole file.** The reader refuses
   anything that is not a stored, unencrypted regular file with consistent sizes inside the file's bounds
   (compressed entries, symbolic links, directory entries, overlapping or out-of-range data, a sum of sizes larger
   than the file itself, which rules out unpacking bombs). `BackupArchivePath` then allows only the layout of
   decision 4: no absolute path, `..`, backslash, `:`, control character, empty component or unknown top-level
   name, canonical UUID folder names, no hidden names except a room's layout draft, and across the set no duplicate,
   no two names that differ only in case or Unicode normalisation, no file used as a folder. Counts, path lengths
   and sizes have limits (`BackupLimits`). The manifest must list exactly the entries, with their sizes. A higher
   `formatVersion` is refused. An archive that was unpacked and zipped again on a Mac (compressed, with `__MACOSX`)
   is therefore refused; that is the price of a small, strict reader.
7. **Three steps: inspect, prepare, commit** (`BackupImporting`). *Inspect* reads the ZIP directory and the manifest,
   applies decision 6 and shows counts, date and size. *Prepare* checks the free space, extracts everything into a
   staging folder outside Documents (`BackupLocations.workURL`, Application Support, same volume), verifies size,
   CRC-32 and SHA-256 of every file, and then reads the JSON files with the app's own codecs: a scan whose
   `meta.json` (or a room's `floorplan.json`) does not decode is left out and counted; an optional file a codec
   refuses (a layout, finishes, a plan edit, a draft) is left out and counted; `catalog.json` must decode or the
   catalog part is left out; a catalog item's model or thumbnail above the size the app itself accepts
   (`CatalogLimits`, 150 MiB and 5 MiB) is left out and counted. It also builds everything the commit needs (for a merge the merged `catalog.json`). Up
   to here Documents is untouched and a failure just deletes the staging folder.
8. **Commit only renames, under a journal.** The commit writes `import-journal.json` (atomically) with the list of
   moves, then for each: move what is in the way into the staging folder's `displaced/`, move the staged item into
   place. Every step is idempotent. A failure moves everything back and deletes the journal. At launch, before
   anything reads Documents, `recoverInterruptedImport()` runs when a journal or staging folder exists: no journal
   means the import never touched the data and the staging folder is deleted; a journal means the commit was
   interrupted and is completed (or, if that fails, undone). Displaced data is deleted only after the journal says
   the import is complete. So at every instant the old data is either in place or recoverable. If a commit can be
   neither finished nor undone, the journal stays for the next launch and the app keeps the data tabs hidden and
   starts no other backup work until it is reopened (`BackupViewModel.needsRestart`). Data that was nevertheless
   written where a displaced folder belongs is never deleted and never blocks the repair: an empty folder is removed,
   anything else is moved to `Documents/Recovered/<import id>/`, which the Files app shows.
9. **Merge: the device wins unless the archive's scan is newer.** A scan the device does not have is added. For the
   same id the copy whose newest file modification date (whole seconds; the manifest carries the dates and the
   import restores them) is later is kept; a tie keeps the device's. A scan is taken or left as a whole, never file
   by file. Catalog items the device does not have are added with their files; an item with the same id stays as it
   is on the device (items have no date). Settings are not touched. **Replace all** is offered only for whole
   backups, needs an explicit confirmation that names what is lost, and replaces `Objects/`, `Rooms/`, `Catalog/`
   and the carried settings; the current data stays in place until prepare has finished.
10. **Screens are closed before a commit and lists are re-read after it.** While an import is prepared and
    committed the tabs that show scans and the catalog are replaced by a progress screen, so no open editor writes
    into a folder that is being swapped. Afterwards the scan list cache is invalidated and the lists and the catalog
    are loaded again; the catalog store and the model caches notice replaced files by their date and size.
11. **No custom file type.** Archives are plain `.zip` files (`UTType.zip`) with a recognisable name
    (`ScanSpace-Backup-<date>.zip`); the manifest, not the file name, says what a file is.

## Alternatives considered

- **`NSFileCoordinator` with `.forUploading`.** It zips a folder with no code of ours, but gives no progress and no
  cancel, needs a staged copy of everything first, compresses (so the reader would need a decompressor, which iOS
  does not offer for ZIP without a dependency) and leaves no place for a manifest written while streaming.
- **A single JSON or property-list file with embedded data.** Not streamable and far too large in memory.
- **A custom concatenated format (tar-like).** Simple to stream, but nothing on a Mac opens it by default, and tar
  needs the same path checks.
- **Compression.** Photos and USDZ files are already compressed; deflate would save little, need a decompressor and
  open the door to unpacking bombs.
- **Checksums with CRC-32 only.** No extra framework, but weak for multi-GB archives; a pure Swift SHA-256 would be
  several times slower than CryptoKit on GB of data.
- **Signing or encrypting the archive.** Would need a key the user must keep; out of scope. The archive is as
  private as the place the user saves it.
- **Merging scans file by file, or "add as a copy" for the same id.** File-level merges can produce a room whose
  layouts do not match its plan. Copies double every scan each time the same backup is imported twice.
- **Extracting straight into Documents and deleting on failure.** A kill halfway leaves a mix of old and new data.
- **Tolerating foreign ZIP features (directory entries, deflate, `__MACOSX`).** More code paths in the part that
  faces hostile input.

## Consequences

- An export needs free space for one more copy of the data, and an import as well; both check first
  (`DiskSpaceProviding`, privacy manifest reasons E174.1 and 85F4.1) and say how much is missing.
- The archive cannot be edited and re-zipped by hand. A user who wants one file out of it unpacks it on a Mac.
- The reader and the path rules are small and each refusal has its own test; new content needs a new allowed shape in
  `BackupArchivePath` and, if older apps cannot ignore it, a new `formatVersion`.
- Launch does one or two file-system checks for an interrupted import before the first frame; only when one exists
  does it do more work.
- "Newer wins" in a merge uses file dates, which a restore sets from the manifest; editing the same room on two
  devices and merging keeps only the later one.
- A backup contains the user's rooms and photos in the clear. The screen and the privacy policy say that it is the
  user's file and where it goes is their choice.
