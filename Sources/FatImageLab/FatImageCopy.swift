import CFatFsPrototype
import Foundation
import NS58Core

/// Offline experiment, not an authorization check for real media.
public enum FatImageCopy {
    public struct Event: Equatable, Sendable {
        public var operation: String
        public var lba: UInt32
        public var blocks: UInt32
    }

    public struct Result {
        public let bytes: Data
        public let volumeLabel: String
        public let sectorSize: Int
    }

    // Only one experiment at a time in upstream FatFs. The adapter serializes
    // mount through verification and invokes the observer synchronously.
    private final class Observer {
        let emit: (Event) -> Void
        init(_ emit: @escaping (Event) -> Void) { self.emit = emit }
    }
    public static let maxImageSize = 128 * 1024 * 1024

    /// Read the volume boot record at offset 0. An incomplete image is not
    /// free space. One exact known BPB/USB-capacity mismatch is allowed for
    /// offline comparison; all transfers remain bounded by the actual buffer.
    public static func copy(image: Data, sectorSize specified: Int? = nil, name: String, contents: Data,
                            onEvent: @escaping (Event) -> Void = { _ in }) throws -> Result {
        try copy(image: image, sectorSize: specified, name: name, contents: contents,
                 allowNS58PlanningWindow: false, onEvent: onEvent)
    }

    // Only the NS58 planner may admit its existing 23-sector read window.
    // FatFs still cannot access any sector beyond the supplied bytes.
    static func copy(image: Data, sectorSize specified: Int?, name: String, contents: Data,
                     allowNS58PlanningWindow: Bool, onEvent: @escaping (Event) -> Void) throws -> Result {
        let b = Array(image.prefix(512))
        guard image.count <= maxImageSize, b.count == 512, b[510] == 0x55, b[511] == 0xaa else {
            throw NS58Error.invalid("Expected a saved FAT volume image with a boot record at byte zero")
        }
        let sector = Int(b[11]) | Int(b[12]) << 8
        guard [512, 1024, 2048, 4096].contains(sector), specified == nil || specified == sector,
              image.count.isMultiple(of: sector) else { throw NS58Error.invalid("Logical sector size mismatch") }
        let small = Int(b[19]) | Int(b[20]) << 8
        let large = Int(b[32]) | Int(b[33]) << 8 | Int(b[34]) << 16 | Int(b[35]) << 24
        guard (small != 0) != (large != 0) else { throw NS58Error.invalid("Ambiguous or missing BPB sector count") }
        let declared = small == 0 ? large : small
        if declared > image.count / sector {
            let ns58Window = allowNS58PlanningWindow && image.count == NS58SavedImage.minimumPlanByteCount
            guard image.count == NS58Constants.reportedDeviceBytes || ns58Window,
                  declared == 123,
                  (try? NS58VersionProbe.inspect(image)) != nil else {
                throw NS58Error.invalid("Truncated image or unrecognized capacity mismatch")
            }
        }
        // A full disk image can include trailing storage outside the volume;
        // it must be just as inaccessible as bytes beyond the physical image.
        let accessibleBytes = min(declared, image.count / sector) * sector
        guard !name.utf8.contains(0), !contents.isEmpty, contents.count <= image.count else {
            throw NS58Error.invalid("Invalid root filename or payload length")
        }
        var copy = image
        var label = [CChar](repeating: 0, count: 80)
        var error = [CChar](repeating: 0, count: 256)
        let observer = Observer(onEvent)
        let status = withExtendedLifetime(observer) {
            copy.withUnsafeMutableBytes { (dest: UnsafeMutableRawBufferPointer) in
                contents.withUnsafeBytes { (src: UnsafeRawBufferPointer) in
                    gk_fatfs_copy(dest.bindMemory(to: UInt8.self).baseAddress, accessibleBytes, UInt32(sector), name,
                                  src.bindMemory(to: UInt8.self).baseAddress, src.count, { ctx, op, lba, count in
                        guard let ctx else { return }
                        let operation = op == GK_FAT_READ ? "READ" : op == GK_FAT_WRITE ? "WRITE" : "SYNC"
                        Unmanaged<Observer>.fromOpaque(ctx).takeUnretainedValue()
                            .emit(Event(operation: operation, lba: lba, blocks: count))
                    }, Unmanaged.passUnretained(observer).toOpaque(), &label, 80, &error, 256)
                }
            }
        }
        func string(_ c: [CChar]) -> String { c.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } }
        guard status == 0 else { throw NS58Error.invalid(string(error)) }
        return Result(bytes: copy, volumeLabel: string(label), sectorSize: sector)
    }
}
