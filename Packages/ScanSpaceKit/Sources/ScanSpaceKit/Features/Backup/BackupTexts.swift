import Foundation

/// The words of backup and restore (Phase 10). Pure, so plurals, sizes and the statements
/// the user relies on are tested.
public enum BackupTexts {
    public static let includedNote =
        "A backup is one ZIP file with your object and room scans, layouts, furniture items and app settings."
    /// Always visible on the Backup page.
    public static let neverIncludedNote =
        "Your Claude API key and your AI data-sharing choice are never part of a backup, so you enter them again "
        + "after a restore. A backup holds your rooms and photos without encryption, so keep the file somewhere "
        + "you trust."
    public static let restoreNote = "Bring back a backup, or add one exported scan. You see what is inside first."
    public static let mergeRule =
        "Adds what is missing and replaces a scan only when the file’s copy is newer; nothing is removed, and "
        + "your furniture items and settings stay as they are."
    public static let replaceAllRule =
        "Removes the scans and furniture on this iPhone and puts the backup’s scans, furniture and settings in "
        + "their place."
    public static let replaceAllTitle = "Replace everything on this iPhone?"
    public static let exportSaved = "Backup saved."
    public static let nothingToImport = "Nothing to import. This iPhone stays as it is."
    public static let estimating = "Working out the size…"
    public static let estimateUnavailable = "The size couldn’t be worked out."
    public static let shareNote = "Save or share the file before you tap Done. Done deletes the temporary copy."
    public static let cancelling = "Cancelling…"
    /// After an import that stopped halfway; the next launch repairs the data.
    public static let restartTitle = "Close and reopen ScanSpace"
    public static let restartMessage =
        "The import stopped halfway. Close ScanSpace and open it again. It then repairs your scans and furniture."

    public static func replaceAllMessage(
        _ summary: BackupArchiveSummary, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let date = dateText(summary.createdAt, locale: locale, timeZone: timeZone)
        return "All object and room scans, their layouts and your furniture items on this iPhone are deleted and "
            + "replaced by the backup from \(date). App settings are replaced too. This can't be undone."
    }

    /// "12 rooms, 3 objects, 5 layouts, 40 furniture items, made on <date>, 1.2 GB".
    public static func summaryLine(
        _ summary: BackupArchiveSummary, locale: Locale = .current, timeZone: TimeZone = .current
    ) -> String {
        let furniture = if let items = summary.catalogItemCount {
            count(items, "furniture item", "furniture items")
        } else {
            count(summary.furnitureModelCount, "furniture model", "furniture models")
        }
        return [
            count(summary.roomScanCount, "room", "rooms"),
            count(summary.objectScanCount, "object", "objects"),
            count(summary.layoutCount, "layout", "layouts"),
            furniture,
            "made on \(dateText(summary.createdAt, locale: locale, timeZone: timeZone))",
            sizeText(summary.totalBytes, locale: locale),
        ].joined(separator: ", ")
    }

    public static func estimateText(_ estimate: BackupEstimate, locale: Locale = .current) -> String {
        "About \(sizeText(estimate.totalBytes, locale: locale)) in \(count(estimate.fileCount, "file", "files")). "
            + "This iPhone needs that much free space to make the backup."
    }

    /// What an import will do, or did when `isDone`. Zero counts are left out.
    public static func planLines(_ plan: BackupImportPlan, isDone: Bool) -> [String] {
        let will = isDone ? "" : "will be "
        var lines: [String] = []
        func add(_ number: Int, _ one: String, _ many: String, _ rest: String) {
            guard number > 0 else { return }
            lines.append("\(count(number, one, many)) \(rest).")
        }
        add(plan.scansAdded, "scan", "scans", "\(will)added")
        add(plan.scansReplaced, "scan", "scans", "\(will)replaced")
        add(plan.scansRemoved, "scan", "scans", "\(will)removed")
        add(plan.scansKept, "scan", "scans", "on this iPhone \(will)kept")
        add(plan.scansSkipped, "scan", "scans", isDone ? "couldn't be read and was left out"
            : "can't be read and will be skipped")
        add(plan.catalogItemsAdded, "furniture item", "furniture items", "\(will)added")
        add(plan.catalogItemsKept, "furniture item", "furniture items", "on this iPhone \(will)kept")
        add(plan.filesSkipped, "damaged file", "damaged files", "\(will)skipped")
        if plan.replacesSettings {
            lines.append(isDone ? "Settings replaced." : "Settings will be replaced.")
        }
        if plan.isEmpty, !isDone {
            lines.insert(nothingToImport, at: 0)
        }
        return lines
    }

    public static func progressTitle(_ phase: BackupProgress.Phase) -> String {
        switch phase {
        case .preparing: "Getting ready…"
        case .copying: "Copying files…"
        case .validating: "Checking the files…"
        case .finishing: "Finishing…"
        }
    }

    /// Whole percent, `0...100`.
    public static func percent(_ progress: BackupProgress) -> Int {
        Int(progress.fraction * 100)
    }

    /// Decimal units, as the Files app counts.
    public static func sizeText(_ bytes: Int64, locale: Locale = .current) -> String {
        let value = Swift.max(bytes, 0)
        if value < 1_000 {
            return value == 1 ? "1 byte" : "\(value) bytes"
        }
        var scaled = Double(value) / 1_000
        var unit = "KB"
        for next in ["MB", "GB"] where scaled >= 1_000 {
            scaled /= 1_000
            unit = next
        }
        return "\(FinishNumberFormat.string(scaled, maxFractionDigits: 1, locale: locale)) \(unit)"
    }

    static func dateText(_ date: Date, locale: Locale, timeZone: TimeZone) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, timeZone: timeZone))
    }

    private static func count(_ number: Int, _ one: String, _ many: String) -> String {
        "\(number) \(number == 1 ? one : many)"
    }
}
