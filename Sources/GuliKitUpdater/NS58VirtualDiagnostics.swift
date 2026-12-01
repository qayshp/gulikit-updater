#if DEBUG
import FatImageLab
import Foundation
import NS58Core

// Deliberately imports no AppKit, AccessoryAccess, IOKit or USBTransport.
// The App entry point dispatches here before creating NSApplication or App.
enum NS58VirtualDiagnostics {
    private enum Scenario: String {
        case success, readError = "read-error", shortRead = "short-read", badFirmware = "bad-firmware"
        case divergentAllocation = "divergent-allocation", write1Error = "write1-error", write2Error = "write2-error"
    }
    private enum Failure: String, Error {
        case injectedRead, injectedWrite, unexpectedRead, unexpectedWrite
    }

    static func run(arguments: [String]) -> Int32 {
        guard arguments.count == 2, arguments[0] == "--virtual-ns58",
              let scenario = Scenario(rawValue: arguments[1]) else {
            FileHandle.standardError.write(Data("Usage: --virtual-ns58 CASE (fixture on stdin).\n".utf8))
            return 64
        }
        typealias Event = NS58InstallTransaction.Event
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        func emit(_ event: Event) {
            if var line = try? encoder.encode(event) {
                line.append(0x0a)
                FileHandle.standardOutput.write(line)
            }
        }
        emit(Event("virtual-start", detail: scenario.rawValue))
        let window = NS58SavedImage.minimumPlanByteCount
        let size = window + NS58Constants.firmwareSize
        var fixture = Data()
        do {
            while fixture.count <= size,
                  let chunk = try FileHandle.standardInput.read(upToCount: min(16 * 1024, size + 1 - fixture.count)),
                  !chunk.isEmpty {
                fixture.append(chunk)
            }
        } catch {
            FileHandle.standardError.write(Data("Cannot read virtual fixture: \(error)\n".utf8))
            return 64
        }
        guard fixture.count == size else {
            FileHandle.standardError.write(Data("Expected exactly \(size) bytes on stdin.\n".utf8))
            return 64
        }
        let baseline = Data(fixture.prefix(window))
        let firmware = Data(fixture.dropFirst(window))
        var media = baseline
        var readCount = 0
        var writeCount = 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let clock = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)) else { return 64 }
        do {
            try NS58InstallTransaction.run(firmware: firmware, timestamp: clock, read: { lba, count in
                readCount += 1
                guard readCount == 1, lba == 0, count == UInt16(NS58FatFsPlanner.readBlockCount) else {
                    throw Failure.unexpectedRead
                }
                if scenario == .readError { throw Failure.injectedRead }
                return scenario == .shortRead ? Data(baseline.dropLast(NS58Constants.bytesPerSector)) : baseline
            }, write: { lba, bytes in
                writeCount += 1
                let blockSize = NS58Constants.bytesPerSector
                guard (writeCount == 1 && lba == UInt32(NS58Constants.firmwareStartLBA)
                        && bytes.count == NS58Constants.firmwareBlocks * blockSize)
                        || (writeCount == 2 && lba == UInt32(NS58Constants.metadataStartLBA)
                            && bytes.count == NS58Constants.metadataBlocks * blockSize) else {
                    throw Failure.unexpectedWrite
                }
                if (scenario == .write1Error && writeCount == 1) || (scenario == .write2Error && writeCount == 2) {
                    throw Failure.injectedWrite
                }
                let start = Int(lba) * blockSize
                media.replaceSubrange(start..<(start + bytes.count), with: bytes)
            }, trace: emit)
            emit(Event("virtual-image", bytes: media.count, sha256: NS58FAT12.sha256(media)))
            emit(Event("virtual-result", detail: "success"))
            return 0
        } catch {
            emit(Event("virtual-result", detail: "rejected"))
            return 2
        }
    }
}
#endif
