import Foundation

/// Presentation only. Neither a transfer nor its follow-up authorizes another write.
public enum NS58InstallOutcome: Equatable, Sendable {
    case none
    case notice(String)
    case awaitingInspection(previousRegistryID: UInt64)
    case inspected(generation: UUID, check: VersionCheck)

    public enum VersionCheck: Equatable, Sendable {
        case verified(String)
        case unrecognized
        case different(String)
        case unexpectedLayout

        public var headline: String {
            switch self {
            case .verified(let version): "Firmware version verified: \(version)"
            case .unrecognized: "Couldn’t verify the firmware version"
            case .different(let version): "Controller reports \(version) instead of \(NS58Constants.expectedVersion)"
            case .unexpectedLayout: "Controller reports \(NS58Constants.expectedVersion), but the disk check failed"
            }
        }

        public var guidance: String {
            switch self {
            case .verified: "This is the version reported by the connected controller."
            case .unrecognized: "The connected controller didn’t report a recognizable version."
            case .different, .unexpectedLayout: "Don’t repeat the reinstall. Check Diagnostics for details."
            }
        }

        public var completion: String? {
            guard case .verified = self else { return nil }
            return "No further action needed. You can turn off the controller."
        }
    }

    public static func afterAcknowledgedWrites(registryID: UInt64, disappeared: Bool) -> Self {
        disappeared
            ? .awaitingInspection(previousRegistryID: registryID)
            : .notice("Update not confirmed: the controller didn’t disconnect within 60 seconds. Don’t retry in the same session. Copy a support summary from Diagnostics.")
    }

    public func message(showRestart: Bool = true) -> String? {
        switch self {
        case .none, .inspected: nil
        case .notice(let text): text
        case .awaitingInspection where !showRestart: nil
        case .awaitingInspection:
            "Transfer finished and the controller disconnected from USB. If it powered itself off, start it normally once, then return to update mode and inspect to check the reported version."
        }
    }

    /// Called only after the app accepts a current read. A new registry entry is
    /// evidence of a fresh connection, not proof that the same unit returned.
    public mutating func acceptInspection(registryID: UInt64, generation: UUID,
        candidateCount: Int, version: String?, baselineMatched: Bool) {
        guard case .awaitingInspection(let previous) = self else { return }
        guard registryID != previous, candidateCount == 1 else {
            self = .notice("Couldn’t verify the version on a single fresh controller connection.")
            return
        }
        let check: VersionCheck = switch version {
        case nil: .unrecognized
        case let value? where value != NS58Constants.expectedVersion: .different(value)
        case let value?: baselineMatched ? .verified(value) : .unexpectedLayout
        }
        self = .inspected(generation: generation, check: check)
    }

    public func check(for activeGeneration: UUID?) -> VersionCheck? {
        guard case .inspected(let generation, let check) = self,
              generation == activeGeneration else { return nil }
        return check
    }
}
