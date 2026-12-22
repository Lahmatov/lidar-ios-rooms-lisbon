import Foundation

public enum ScanStoreError: Error, Equatable, Sendable, LocalizedError {
    case invalidName
    case nameTooLong(maxLength: Int)
    case scanNotFound(UUID)
    case corruptedMetadata(UUID)
    case invalidFileName(String)
    case missingFile(String)
    case fileSystem(String)

    public var errorDescription: String? {
        switch self {
        case .invalidName:
            "The name must not be empty."
        case .nameTooLong(let maxLength):
            "The name must be at most \(maxLength) characters."
        case .scanNotFound:
            "This scan no longer exists. It may have been deleted in the Files app."
        case .corruptedMetadata:
            "The scan's meta.json is missing or unreadable."
        case .invalidFileName(let name):
            "“\(name)” is not a valid file name."
        case .missingFile(let name):
            "“\(name)” does not exist in the scan folder."
        case .fileSystem(let message):
            "File system error: \(message)"
        }
    }
}
