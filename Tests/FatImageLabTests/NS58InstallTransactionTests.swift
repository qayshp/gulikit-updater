import Foundation
import Testing
@testable import FatImageLab
import NS58Core

struct NS58InstallTransactionTests {
    private enum TransportError: Error { case read, write }

    @Test func deliversOriginalBuffersInOrderAndTracesEachAcknowledgment() throws {
        let plan = Self.plan()
        var attempted: [NS58FatFsPlanner.Write] = []
        var events: [NS58InstallTransaction.Event] = []
        try NS58InstallTransaction.deliver(plan, write: { lba, bytes in
            #expect(events.last?.phase == "write-start")
            #expect(events.last?.lba == lba)
            attempted.append(.init(lba: lba, bytes: bytes))
        }, trace: { events.append($0) })

        #expect(attempted.map(\.lba) == [10, 1])
        #expect(attempted.map(\.bytes) == plan.map(\.bytes))
        #expect(events.map(\.phase) == ["write-start", "write-ack", "write-start", "write-ack"])
        let starts = events.filter { $0.phase == "write-start" }
        #expect(starts.compactMap(\.lba) == [10, 1])
        #expect(starts.compactMap(\.blocks) == [13, 3])
        #expect(starts.compactMap(\.bytes) == [53_248, 12_288])
        #expect(starts.compactMap(\.sha256) == plan.map { NS58FAT12.sha256($0.bytes) })
        #expect(events.filter { $0.phase == "write-ack" }.compactMap(\.lba) == [10, 1])
    }

    @Test(arguments: [1, 2])
    func writeFailureStopsImmediatelyWithoutRetryOrFalseAcknowledgment(_ failedAttempt: Int) {
        let plan = Self.plan()
        var attempted: [UInt32] = []
        var events: [NS58InstallTransaction.Event] = []
        #expect(throws: (any Error).self) {
            try NS58InstallTransaction.deliver(plan, write: { lba, bytes in
                attempted.append(lba)
                if attempted.count <= plan.count {
                    #expect(bytes == plan[attempted.count - 1].bytes)
                }
                if attempted.count == failedAttempt { throw TransportError.write }
            }, trace: { events.append($0) })
        }
        let expectedPhases = failedAttempt == 1
            ? ["write-start", "write-failed"]
            : ["write-start", "write-ack", "write-start", "write-failed"]
        #expect(attempted == Array([UInt32(10), 1].prefix(failedAttempt)))
        #expect(events.map(\.phase) == expectedPhases)
        #expect(events.last?.lba == attempted.last)
    }

    @Test func validatesBothExtentsBeforeAttemptingTheFirstWrite() {
        let plan = Self.plan()
        let invalidPlans: [[NS58FatFsPlanner.Write]] = [
            [],
            [plan[0]],
            [plan[0], plan[1], plan[1]],
            [plan[1], plan[0]],
            [.init(lba: 11, bytes: plan[0].bytes), plan[1]],
            [plan[0], .init(lba: 2, bytes: plan[1].bytes)],
            [.init(lba: 10, bytes: Data(plan[0].bytes.dropLast())), plan[1]],
            [plan[0], .init(lba: 1, bytes: Data(plan[1].bytes.dropLast(4096)))],
        ]
        for invalid in invalidPlans {
            var attempts = 0
            var writeEvents = 0
            #expect(throws: (any Error).self) {
                try NS58InstallTransaction.deliver(invalid, write: { _, _ in
                    attempts += 1
                }, trace: { event in
                    if event.phase.hasPrefix("write-") { writeEvents += 1 }
                })
            }
            #expect(attempts == 0)
            #expect(writeEvents == 0)
        }
    }

    @Test func readFailurePreventsAllWritesAndIsNotRetried() {
        var reads = 0
        var writes = 0
        var events: [NS58InstallTransaction.Event] = []
        #expect(throws: (any Error).self) {
            try NS58InstallTransaction.run(firmware: Self.syntheticFirmware, read: { lba, count in
                reads += 1
                #expect(lba == 0 && count == 23)
                throw TransportError.read
            }, write: { _, _ in writes += 1 }, trace: { events.append($0) })
        }
        #expect(reads == 1)
        #expect(writes == 0)
        #expect(events.map(\.phase) == ["read-start", "read-failed"])
        #expect(events.first?.lba == 0)
        #expect(events.first?.blocks == 23)
    }

    @Test(arguments: [22, 24])
    func malformedReadLengthPreventsAllWrites(_ blocks: Int) {
        var readCount = 0
        var writeCount = 0
        var events: [NS58InstallTransaction.Event] = []
        #expect(throws: (any Error).self) {
            try NS58InstallTransaction.run(firmware: Self.syntheticFirmware, read: { lba, count in
                readCount += 1
                #expect(lba == 0 && count == 23)
                return Data(repeating: 0, count: blocks * 4096)
            }, write: { _, _ in writeCount += 1 }, trace: { events.append($0) })
        }
        #expect(readCount == 1)
        #expect(writeCount == 0)
        #expect(events.first?.phase == "read-start")
        #expect(events.last?.phase.hasSuffix("-failed") == true)
        #expect(!events.contains { $0.phase.hasPrefix("write-") || $0.phase == "transfer-acknowledged" })
    }

    // These bytes test the delivery boundary only; the signed replay harness
    // exercises the full transaction with verified firmware from the captures.
    private static func plan() -> [NS58FatFsPlanner.Write] {
        [
            .init(lba: 10, bytes: Data(repeating: 0xa5, count: 53_248)),
            .init(lba: 1, bytes: Data(repeating: 0x5a, count: 12_288)),
        ]
    }

    private static let syntheticFirmware = Data(repeating: 0, count: NS58Constants.firmwareSize)
}
