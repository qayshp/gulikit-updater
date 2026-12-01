import Foundation
import NS58Core

/// Transport-independent read, parity check and two-write delivery.
/// The app supplies its claimed USB transport; the virtual harness supplies RAM.
public enum NS58InstallTransaction {
    public struct Event: Codable, Sendable {
        public let phase: String
        public let lba: UInt32?
        public let blocks: Int?
        public let bytes: Int?
        public let sha256: String?
        public let detail: String?
        public let elapsedMicroseconds: UInt64?

        public init(_ phase: String, lba: UInt32? = nil, blocks: Int? = nil, bytes: Int? = nil,
                    sha256: String? = nil, detail: String? = nil, elapsedMicroseconds: UInt64? = nil) {
            self.phase = phase
            self.lba = lba
            self.blocks = blocks
            self.bytes = bytes
            self.sha256 = sha256
            self.detail = detail
            self.elapsedMicroseconds = elapsedMicroseconds
        }
    }

    public static func run(
        firmware: Data, timestamp: Date = Date(),
        read: (UInt32, UInt16) throws -> Data, write: (UInt32, Data) throws -> Void,
        trace: @escaping (Event) -> Void = { _ in }
    ) throws {
        let start = DispatchTime.now().uptimeNanoseconds
        let emit: (Event) -> Void = { event in
            trace(Event(event.phase, lba: event.lba, blocks: event.blocks, bytes: event.bytes,
                        sha256: event.sha256, detail: event.detail,
                        elapsedMicroseconds: (DispatchTime.now().uptimeNanoseconds - start) / 1_000))
        }
        let blocks = NS58FatFsPlanner.readBlockCount
        let sector = NS58Constants.bytesPerSector
        emit(Event("read-start", lba: 0, blocks: blocks, bytes: blocks * sector))
        let baseline: Data
        do {
            baseline = try read(0, UInt16(blocks))
        } catch {
            emit(Event("read-failed", lba: 0, blocks: blocks, detail: String(describing: error)))
            throw error
        }
        emit(Event("read-return", lba: 0, blocks: baseline.count / sector,
                   bytes: baseline.count, sha256: NS58FAT12.sha256(baseline)))
        emit(Event("plan-start"))
        let plan: NS58FatFsPlanner.Plan
        do {
            plan = try NS58FatFsPlanner.makeUpdatePlan(baseline: baseline, firmware: firmware, timestamp: timestamp) { event in
                if event.operation == "SYNC" {
                    emit(Event("fatfs-sync"))
                } else {
                    let phase = event.operation == "READ" ? "fatfs-read" : "fatfs-write"
                    emit(Event(phase, lba: event.lba, blocks: Int(event.blocks), bytes: Int(event.blocks) * sector))
                }
            }
        } catch {
            emit(Event("plan-failed", detail: String(describing: error)))
            throw error
        }
        emit(Event("plan-verified", detail: "Both write buffers and the complete image match the original planner"))
        try deliver(plan.writes, write: write, trace: emit)
        emit(Event("transfer-acknowledged"))
    }

    static func deliver(_ writes: [NS58FatFsPlanner.Write], write: (UInt32, Data) throws -> Void,
                        trace: (Event) -> Void) throws {
        let sector = NS58Constants.bytesPerSector
        guard writes.count == 2,
              writes[0].lba == UInt32(NS58Constants.firmwareStartLBA),
              writes[0].bytes.count == NS58Constants.firmwareBlocks * sector,
              writes[1].lba == UInt32(NS58Constants.metadataStartLBA),
              writes[1].bytes.count == NS58Constants.metadataBlocks * sector else {
            throw NS58Error.invalid("NS58 transfer extents differ from the validated two-write sequence")
        }
        // Each callback must acknowledge successfully before the next begins.
        // Never retry here: failure can mean the device received some bytes.
        for record in writes {
            let count = record.bytes.count
            let digest = NS58FAT12.sha256(record.bytes)
            trace(Event("write-start", lba: record.lba, blocks: count / sector, bytes: count, sha256: digest))
            do {
                try write(record.lba, record.bytes)
            } catch {
                trace(Event("write-failed", lba: record.lba, blocks: count / sector, bytes: count,
                            sha256: digest, detail: String(describing: error)))
                throw error
            }
            trace(Event("write-ack", lba: record.lba, blocks: count / sector, bytes: count, sha256: digest))
        }
    }
}
