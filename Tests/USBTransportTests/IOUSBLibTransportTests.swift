import Foundation
import Testing
import USBTransport
import USBTransportTestSupport

struct IOUSBLibTransportTests {
    private let capacity = Data([0, 0, 0, 118, 0, 0, 16, 0])
    private let baseline = Data(repeating: 0x5a, count: 23 * 4096)

    private func status(_ tag: UInt8) -> Data {
        Data("USBS".utf8) + Data([tag]) + Data(repeating: 0, count: 8)
    }

    private func inspection() -> GUMockInterface {
        let mock = GUMockInterface()
        mock.responses = [capacity, status(1), baseline, status(2)]
        return mock
    }

    @Test(arguments: [false, true])
    func inspectsUsingPipeReferencesNotEndpointAddresses(reversed: Bool) throws {
        let mock = inspection()
        mock.reversed = reversed
        let transport = try mock.makeTransport()
        #expect(try transport.readCapacity() == capacity)
        #expect(try transport.readBlocks(atLBA: 0, count: 23) == baseline)
        let (input, output) = reversed ? (2, 1) : (1, 2)
        #expect(mock.transfers == [
            "OUT \(output):31", "IN \(input):64", "IN \(input):64",
            "OUT \(output):31", "IN \(input):94208", "IN \(input):13",
        ])
        // Tag and transfer length are little-endian; READ(10)'s block count is big-endian.
        let cbw = Data("USBC".utf8)
        let expected: [Data] = [
            cbw + Data([1, 0, 0, 0, 8, 0, 0, 0, 0x80, 0, 10, 0x25]) + Data(repeating: 0, count: 15),
            cbw + Data([2, 0, 0, 0, 0, 0x70, 1, 0, 0x80, 0, 10, 0x28, 0, 0, 0, 0, 0, 0, 0, 23])
                + Data(repeating: 0, count: 7),
        ]
        #expect(mock.sent == expected)
        transport.close()
        transport.close()
        #expect(mock.queries == 1 && mock.pluginReleases == 1)
        #expect(mock.opens == 1 && mock.closes == 1 && mock.releases == 1)
        #expect(mock.unexpectedCalls == 0)
    }

    @Test func failedQueryReleasesOnlyPlugin() {
        let mock = GUMockInterface()
        mock.failQuery = true
        #expect(throws: Error.self) { try mock.makeTransport() }
        #expect(mock.queries == 1 && mock.pluginReleases == 1)
        #expect(mock.opens == 0 && mock.closes == 0 && mock.releases == 0)
        #expect(mock.transfers.isEmpty && mock.unexpectedCalls == 0)
    }

    @Test func failedOpenReleasesWithoutClosingOrRetrying() {
        let mock = GUMockInterface()
        mock.failOpen = true
        #expect(throws: Error.self) { try mock.makeTransport() }
        #expect(mock.opens == 1 && mock.closes == 0 && mock.releases == 1)
        #expect(mock.transfers.isEmpty)
    }

    enum Mismatch: CaseIterable {
        case vendor, product, configuration, number, alternate, classCode, subclassCode, protocolCode
        case endpointCount, duplicateDirection, endpointNumber, transferType, packetSize
    }

    @Test(arguments: Mismatch.allCases)
    func rejectsMismatchedInterfaceBeforeBulkIO(_ mismatch: Mismatch) {
        let mock = GUMockInterface()
        switch mismatch {
        case .vendor: mock.vendor = 0
        case .product: mock.product = 0
        case .configuration: mock.configuration = 2
        case .number: mock.number = 0
        case .alternate: mock.alternate = 1
        case .classCode: mock.classCode = 3
        case .subclassCode: mock.subclassCode = 0
        case .protocolCode: mock.protocolCode = 0
        case .endpointCount: mock.endpointCount = 3
        case .duplicateDirection: mock.duplicateDirection = true
        case .endpointNumber: mock.endpointNumber = 1
        case .transferType: mock.transferType = 3
        case .packetSize: mock.packetSize = 32
        }
        #expect(throws: Error.self) { try mock.makeTransport() }
        #expect(mock.releases == 1 && mock.closes == mock.opens)
        #expect(mock.transfers.isEmpty && mock.unexpectedCalls == 0)
    }

    private func expectTerminalFailure(_ mock: GUMockInterface, after count: Int) throws {
        let transport = try mock.makeTransport()
        #expect(throws: Error.self) {
            _ = try transport.readCapacity()
            _ = try transport.readBlocks(atLBA: 0, count: 23)
        }
        #expect(throws: Error.self) { try transport.readCapacity() }
        #expect(throws: Error.self) { try transport.readBlocks(atLBA: 0, count: 23) }
        transport.close()
        #expect(mock.transfers.count == count)
        #expect(mock.closes == 1 && mock.releases == 1 && mock.unexpectedCalls == 0)
    }

    @Test(arguments: 1...6)
    func timeoutAtAnyPhaseIsTerminal(phase: Int) throws {
        let mock = inspection()
        mock.failTransfer = UInt(phase)
        try expectTerminalFailure(mock, after: phase)
    }

    @Test func malformedPacketsAreTerminal() throws {
        var residue = status(2)
        residue[8] = 1
        var failed = status(2)
        failed[12] = 1
        for (index, packet, phase) in [(0, status(1), 2), (0, Data(capacity.dropLast()), 2),
                                       (1, status(2), 3), (2, Data(baseline.dropLast()), 5),
                                       (3, residue, 6), (3, failed, 6),
                                       (3, Data(status(2).dropLast()), 6), (3, status(1), 6)] {
            let mock = inspection()
            mock.responses[index] = packet
            try expectTerminalFailure(mock, after: phase)
        }
    }

    @Test(arguments: [false, true])
    func refusesEvenWellFormedWriteAndExplicitResetWithoutIO(reset: Bool) throws {
        let mock = GUMockInterface()
        let transport = try mock.makeTransport()
        if reset {
            #expect(throws: Error.self) { try transport.resetBulkOnlyTransport() }
        } else {
            let firmware = Data(repeating: 0, count: 13 * 4096)
            #expect(throws: Error.self) { try transport.writeBlocks(atLBA: 10, data: firmware) }
            let metadata = Data(repeating: 0, count: 3 * 4096)
            #expect(throws: Error.self) { try transport.writeBlocks(atLBA: 1, data: metadata) }
        }
        transport.close()
        #expect(mock.transfers.isEmpty && mock.unexpectedCalls == 0)
        #expect(mock.closes == 1 && mock.releases == 1)
    }
}
