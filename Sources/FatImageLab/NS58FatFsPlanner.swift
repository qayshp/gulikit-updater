import Foundation
import NS58Core

/// Prototype NS58 path: build the file in RAM and fail closed unless the entire
/// result agrees with the existing updater. No USB or fallback writer here.
public enum NS58FatFsPlanner {
    public static let readBlockCount = NS58Constants.firmwareStartLBA + NS58Constants.firmwareBlocks

    public struct Write: Sendable {
        public let lba: UInt32
        public let bytes: Data
    }
    public struct Plan: Sendable {
        public let writes: [Write]
        public let updatedImage: Data
    }

    public static func makeUpdatePlan(
        baseline: Data, firmware: Data, timestamp: Date = Date(),
        onEvent: @escaping (FatImageCopy.Event) -> Void = { _ in }
    ) throws -> Plan {
        guard baseline.count == NS58SavedImage.minimumPlanByteCount else {
            throw NS58Error.invalid("NS58 FatFs planning requires the exact \(readBlockCount)-sector read window")
        }
        // This also checks the original baseline and the pinned firmware.
        let reference = try NS58FAT12.makeUpdatePlan(
            baseline: Data(baseline), firmware: firmware, firmwareFilename: NS58Constants.firmwareName,
            timestamp: timestamp
        )
        let prepared = try FatImageCopy.copy(
            image: Data(baseline), sectorSize: NS58Constants.bytesPerSector, name: NS58Constants.firmwareName,
            contents: firmware, allowNS58PlanningWindow: true, onEvent: onEvent
        )
        return try finalize(prepared.bytes, matching: reference)
    }

    static func finalize(_ prepared: Data, matching reference: NS58UpdatePlan) throws -> Plan {
        let sector = NS58Constants.bytesPerSector
        let shortEntry = NS58Constants.rootDirectoryLBA * sector + 192
        let timestampFields = [(shortEntry + 14)..<(shortEntry + 20), (shortEntry + 22)..<(shortEntry + 26)]
        guard prepared.count == reference.updatedImage.count,
              prepared.count == NS58SavedImage.minimumPlanByteCount,
              prepared[shortEntry..<(shortEntry + 11)].elementsEqual(NS58Constants.shortName),
              prepared[shortEntry + 11] == 0x20 else {
            throw NS58Error.invalid("Unexpected NS58 FatFs image size or directory entry; no writes planned")
        }

        // The vendored FatFs clock is fixed and f_close leaves access date
        // unset. Apply the same created/accessed/modified values as the original
        // planner, without touching attributes, case flags, cluster or size.
        var updated = prepared
        for field in timestampFields {
            updated.replaceSubrange(field, with: reference.updatedImage[field])
        }
        guard updated == reference.updatedImage else {
            throw NS58Error.invalid("NS58 FatFs image differs outside the timestamp fields; no writes planned")
        }

        func write(lba: Int, blocks: Int) -> Write {
            Write(lba: UInt32(lba), bytes: updated.subdata(in: (lba * sector)..<((lba + blocks) * sector)))
        }
        let payload = write(lba: NS58Constants.firmwareStartLBA, blocks: NS58Constants.firmwareBlocks)
        let metadata = write(lba: NS58Constants.metadataStartLBA, blocks: NS58Constants.metadataBlocks)
        guard payload.bytes == reference.firmwarePayload, metadata.bytes == reference.metadataPayload else {
            throw NS58Error.invalid("NS58 FatFs write buffers differ from the original planner; no writes planned")
        }
        return Plan(writes: [payload, metadata], updatedImage: updated)
    }
}
