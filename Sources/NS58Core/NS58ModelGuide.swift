import Foundation

/// A routing hint from the person holding the controller, never device identity
/// or the separate, post-inspection confirmation required to write firmware.
public struct NS58ModelGuide: Sendable {
    public enum Label: Int, CaseIterable, Sendable {
        case undecided, ns58, ns59, other

        public var catalogID: String? {
            switch self {
            case .ns58: "ns58-main"
            case .ns59: "ns59-main"
            case .undecided, .other: nil
            }
        }

        public var title: String {
            switch self {
            case .undecided: "Choose the model code…"
            case .ns58: "NS58 — Elves 2"
            case .ns59: "NS59 — Elves 2 Pro"
            case .other: "Another code or not sure"
            }
        }

        public var guidance: String {
            switch self {
            case .undecided: "Look for the model code on the back, such as NS58 or NS59. USB alone can’t tell us which model you have."
            case .ns58: "Inspect Controller reads the firmware version without installing anything. Allow access if your Mac asks."
            case .ns59: "Elves 2 Pro uses different firmware. Open Firmware Library for its official downloads and instructions."
            case .other: "Don’t guess. Use Firmware Library to find your model. Check the packaging if the code is hard to read."
            }
        }
    }

    public private(set) var label: Label = .undecided
    private var generation: UUID?
    public init() {}

    /// nil includes both no controller and more than one controller.
    public mutating func track(singleAttachment current: UUID?) {
        if generation != current { label = .undecided }
        generation = current
    }

    public mutating func select(_ choice: Label, for current: UUID?) {
        guard let current, current == generation else { return }
        label = choice
    }

    public func allowsInspection(of current: UUID?) -> Bool {
        current != nil && current == generation && label == .ns58
    }
}
