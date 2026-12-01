import Foundation
import Testing
import FatImageLab

/// Synthetic volumes and ordinary, non-firmware payloads only. The test reads
/// back the raw FAT chain itself, independently of FatFs's own remount check.
struct FatImageLabTests {
    @Test(arguments: [512, 1024, 2048, 4096])
    func copiesIntoPartlyOccupiedFAT12(_ sector: Int) throws {
        try exercise(Fixture(sector: sector, bits: 12))
    }

    @Test func copiesIntoPartlyOccupiedFAT16() throws {
        try exercise(Fixture(sector: 512, bits: 16))
    }

    private func exercise(_ f: Fixture) throws {
        let name = "Test_Fixture_V1.2.bin"
        let payload = Data((0..<(2 * f.sector + 39)).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        let before = f.image
        var events: [FatImageCopy.Event] = []
        let result = try FatImageCopy.copy(image: f.image, name: name, contents: payload) { events.append($0) }
        let after = result.bytes
        #expect(result.volumeLabel == "LABDISK")
        #expect(result.sectorSize == f.sector)
        #expect(before == f.image)
        #expect(after.count == before.count)
        #expect(events.contains { $0.operation == "WRITE" })
        #expect(events.filter { $0.operation != "SYNC" }.allSatisfy {
            $0.blocks != 0 && UInt64($0.lba) + UInt64($0.blocks) <= UInt64(f.sectors)
        })
        #expect(after.prefix(f.sector) == before.prefix(f.sector))
        // Both occupied clusters contain the original two-block file (2 → 4);
        // the new multi-cluster allocation cannot assume contiguous free space.
        #expect(f.entry(after, 2) == 4 && f.entry(after, 4) == f.end)
        for c in [2, 4] {
            let block = f.block(c)
            #expect(before[block] == after[block])
        }
        #expect(after[f.root..<(f.root+64)] == before[f.root..<(f.root+64)])
        let fatSize = f.sector * f.fatSectors
        #expect(after[f.sector..<(f.sector+fatSize)] == after[(f.sector+fatSize)..<(f.sector+2*fatSize)])

        var parts: [[UInt16]] = []
        var shortEntry: Int?
        for p in stride(from: f.root + 64, to: f.root + f.sector, by: 32) {
            if after[p] == 0 { break }
            if after[p+11] == 0x0F {
                parts.insert([1,3,5,7,9,14,16,18,20,22,24,28,30].map { UInt16(le(after, p + $0, 2)) }, at: 0)
            } else {
                shortEntry = p
                break
            }
        }
        let p = try #require(shortEntry)
        let units = parts.flatMap { $0 }.prefix { $0 != 0 && $0 != 0xffff }
        #expect(String(decoding: units, as: UTF16.self) == name)
        #expect(le(after, p+28, 4) == payload.count)
        var cluster = le(after, p+26, 2), seen = Set<Int>(), restored = Data()
        for _ in 0..<3 {
            try #require(cluster >= 2 && f.block(cluster).upperBound <= after.count)
            try #require(cluster != 2 && cluster != 4 && seen.insert(cluster).inserted)
            restored.append(after[f.block(cluster)])
            cluster = f.entry(after, cluster)
        }
        #expect(cluster >= f.end - 7)
        #expect(restored.prefix(payload.count) == payload)
    }

    @Test func duplicateFileIsNotOverwritten() throws {
        let f = Fixture(sector: 512, bits: 12)
        #expect(throws: (any Error).self) {
            try FatImageCopy.copy(image: f.image, name: "Keep.bin", contents: Data([1, 2, 3]))
        }
    }

    @Test func trailingStorageIsOutsideFATVolume() throws {
        let f = Fixture(sector: 512, bits: 12)
        let tail = Data(repeating: 0x7d, count: 4 * f.sector)
        var events: [FatImageCopy.Event] = []
        let result = try FatImageCopy.copy(image: f.image + tail, name: "LAB.BIN", contents: Data([1, 2])) {
            events.append($0)
        }
        #expect(result.bytes.suffix(tail.count) == tail)
        #expect(events.filter { $0.operation != "SYNC" }.allSatisfy { Int($0.lba) + Int($0.blocks) <= f.sectors })
    }

    @Test func rejectsTruncationWrongGeometryAndInvalidBootRecord() {
        let f = Fixture(sector: 4096, bits: 12)
        var badSignature = f.image
        badSignature[510] = 0
        var badBPB = f.image
        badBPB[13] = 0 // Sectors per cluster cannot be zero.
        var ambiguousCount = f.image
        ambiguousCount[32] = 96 // Both 16-bit and 32-bit count fields set.
        for invalid in [Data(f.image.dropLast()), Data(f.image.dropLast(4096)), badSignature, badBPB, ambiguousCount] {
            #expect(throws: (any Error).self) {
                try FatImageCopy.copy(image: invalid, name: "NEW.BIN", contents: Data([7]))
            }
        }
        #expect(throws: (any Error).self) {
            try FatImageCopy.copy(image: f.image, sectorSize: 512, name: "NEW.BIN", contents: Data([7]))
        }
    }
}

private func le(_ b: Data, _ at: Int, _ width: Int) -> Int {
    (0..<width).reduce(0) { $0 | (Int(b[at+$1]) << (8*$1)) }
}

private struct Fixture {
    let sector, bits, fatSectors, sectors, root, dataStart, end: Int
    let image: Data

    func block(_ cluster: Int) -> Range<Int> {
        let start = (dataStart + cluster - 2) * sector
        return start..<(start + sector)
    }
    func entry(_ bytes: Data, _ cluster: Int) -> Int {
        if bits == 16 { return le(bytes, sector + 2 * cluster, 2) }
        let packed = le(bytes, sector + cluster + cluster / 2, 2)
        return (packed >> (cluster.isMultiple(of: 2) ? 0 : 4)) & 0xfff
    }

    init(sector: Int, bits: Int) {
        self.sector = sector; self.bits = bits
        // 96 sectors exercises the upstream fix lowering the minimum from 128.
        sectors = bits == 12 ? 96 : 5000
        fatSectors = bits == 12 ? 1 : 20
        end = bits == 12 ? 0xfff : 0xffff
        root = (1 + 2 * fatSectors) * sector
        dataStart = root / sector + 1
        var b = Data(repeating: 0, count: sectors * sector)
        func put(_ at: Int, _ value: Int, _ width: Int) {
            for n in 0..<width { b[at+n] = UInt8(truncatingIfNeeded: value >> (n*8)) }
        }
        func ascii(_ at: Int, _ value: String) {
            b.replaceSubrange(at..<(at + value.utf8.count), with: value.utf8)
        }
        b.replaceSubrange(0..<3, with: [0xeb, 0x3c, 0x90]); ascii(3, "MSDOS5.0")
        put(11, sector, 2); b[13] = 1; b[14] = 1; b[16] = 2
        put(17, sector/32, 2); put(19, sectors, 2); b[21] = 0xf8; put(22, fatSectors, 2)
        b[24] = 1; b[26] = 1; b[38] = 0x29; ascii(43, "LABDISK    ")
        ascii(54, bits == 12 ? "FAT12   " : "FAT16   "); b[510] = 0x55; b[511] = 0xaa
        for base in [sector, sector * (1 + fatSectors)] {
            if bits == 12 {
                b.replaceSubrange(base..<(base+8), with: [0xf8, 0xff, 0xff, 0x04, 0x00, 0x00, 0xff, 0x0f])
            } else {
                put(base, 0xfff8, 2); put(base+2, end, 2); put(base+4, 4, 2); put(base+8, end, 2)
            }
        }
        ascii(root, "LABDISK    "); b[root+11] = 0x08
        ascii(root+32, "KEEP    BIN"); b[root+43] = 0x20; put(root+58, 2, 2); put(root+60, 2*sector, 4)
        for index in [0, 2] {
            let p = (dataStart + index) * sector
            b.replaceSubrange(p..<(p+sector), with: repeatElement(UInt8(0xa5 + index), count: sector))
        }
        image = b
    }
}
