import Foundation
import Testing
@testable import FatImageLab
@testable import NS58Core

struct NS58FatFsPlannerTests {
    private static let shortEntry = 3 * 4096 + 192
    private static let protectedOffsets: [Int] = [
        0, 4096, shortEntry + 12, shortEntry + 13, shortEntry + 20,
        shortEntry + 26, 7 * 4096, 10 * 4096, 23 * 4096 - 1,
    ]

    @Test func alignsTimestampsAndDerivesTheTwoExactWrites() throws {
        let reference = makeReference()
        var raw = reference.updatedImage
        raw.replaceSubrange((Self.shortEntry + 14)..<(Self.shortEntry + 20), with: [0, 0, 0x21, 0x5a, 0, 0])
        raw.replaceSubrange((Self.shortEntry + 22)..<(Self.shortEntry + 26), with: [0, 0, 0x21, 0x5a])
        let plan = try NS58FatFsPlanner.finalize(raw, matching: reference)
        #expect(plan.updatedImage == reference.updatedImage)
        #expect(plan.writes.map(\.lba) == [10, 1])
        #expect(plan.writes.map { $0.bytes.count } == [53_248, 12_288])
        #expect(plan.writes.map(\.bytes) == [reference.firmwarePayload, reference.metadataPayload])
    }

    @Test(arguments: Self.protectedOffsets)
    func refusesAnyChangeOutsideLegacyTimestampFields(_ offset: Int) {
        let reference = makeReference()
        var raw = reference.updatedImage
        raw[offset] ^= 0xff
        #expect(throws: NS58Error.self) { try NS58FatFsPlanner.finalize(raw, matching: reference) }
    }

    private func makeReference() -> NS58UpdatePlan {
        // Synthetic final image for testing the parity gate only. A real
        // planner run (including firmware verification) uses saved captures.
        var img = Data(repeating: 0, count: 23 * 4096)
        img.replaceSubrange(Self.shortEntry..<(Self.shortEntry + 11), with: NS58Constants.shortName)
        img[Self.shortEntry + 11] = 0x20
        img.replaceSubrange((Self.shortEntry + 14)..<(Self.shortEntry + 20), with: [1, 2, 3, 4, 5, 6])
        img.replaceSubrange((Self.shortEntry + 22)..<(Self.shortEntry + 26), with: [1, 2, 3, 4])
        return NS58UpdatePlan(firmwarePayload: img.subdata(in: (10 * 4096)..<(23 * 4096)),
                              metadataPayload: img.subdata(in: 4096..<(4 * 4096)), updatedImage: img)
    }
}
