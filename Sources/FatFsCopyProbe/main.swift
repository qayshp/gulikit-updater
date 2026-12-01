import Darwin
import Foundation
import FatImageLab
import FirmwareDownload
import NS58Core

private let usage = """
    fatfs-copy-probe --image saved.img (--firmware NS58.bin-or.zip | --download-supported)
                     [--sector-size BYTES] [--output new.img] [--compare-ns58-plan]
    Image-only. Uses the existing verified NS58 V3.7 importer or pinned mirror.
    The FAT volume must start at byte zero. The input image is never overwritten.
    Omit --output to print the RAM-disk trace without saving a copy.
    --compare-ns58-plan uses the app's exact 23-sector window and tests both
    proposed USB buffers against the original planner; it never sends them.
    """

private func posixError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }

private func readImage(_ url: URL) throws -> Data {
    var before = stat(), after = stat()
    guard lstat(url.path, &before) == 0 else { throw posixError() }
    guard before.st_mode & S_IFMT == S_IFREG else { throw NS58Error.invalid("Image must be a saved regular file") }
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw posixError() }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    guard fstat(fd, &after) == 0, after.st_mode & S_IFMT == S_IFREG,
          before.st_dev == after.st_dev, before.st_ino == after.st_ino,
          after.st_size >= 512, after.st_size <= FatImageCopy.maxImageSize else {
        throw NS58Error.invalid("Image changed, is too small, or exceeds the 128 MiB research limit")
    }
    var result = Data()
    while let chunk = try file.read(upToCount: min(1 << 20, Int(after.st_size) + 1 - result.count)), !chunk.isEmpty {
        result.append(chunk)
        guard result.count <= after.st_size else { throw NS58Error.invalid("Image grew during the read") }
    }
    guard result.count == after.st_size else { throw NS58Error.invalid("Image shrank during the read") }
    return result
}

private func saveNewImage(_ data: Data, to url: URL) throws {
    guard url.pathExtension.lowercased() == "img" else { throw NS58Error.invalid("Output must be a new .img file") }
    let directory = url.deletingLastPathComponent().resolvingSymlinksInPath()
    let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw posixError() }
    defer { close(fd) }
    var original = stat(), checked = stat()
    guard fstat(fd, &original) == 0 else { throw posixError() }
    let attrs = try directory.resourceValues(forKeys: [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRemovableKey])
    guard attrs.volumeIsLocal == true, attrs.volumeIsInternal == true, attrs.volumeIsRemovable == false,
          lstat(directory.path, &checked) == 0, checked.st_dev == original.st_dev, checked.st_ino == original.st_ino else {
        throw NS58Error.invalid("Only new image files on internal, non-removable storage are supported")
    }
    // Publish a complete file only. Never clobber existing files, including links.
    let temporary = ".fatfs-probe-\(UUID().uuidString).tmp"
    let out = openat(fd, temporary, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard out >= 0 else { throw posixError() }
    defer { unlinkat(fd, temporary, 0) }
    let file = FileHandle(fileDescriptor: out, closeOnDealloc: true)
    try file.write(contentsOf: data)
    try file.close()
    guard renameatx_np(fd, temporary, fd, url.lastPathComponent, UInt32(RENAME_EXCL)) == 0 else { throw posixError() }
}

private func run() async throws {
    let args = Array(CommandLine.arguments.dropFirst())
    if args == ["--help"] { print(usage); return }
    var values = [String: String]()
    var download = false, compare = false, i = 0
    while i < args.count {
        let key = args[i]; i += 1
        if key == "--download-supported", !download { download = true; continue }
        if key == "--compare-ns58-plan", !compare { compare = true; continue }
        guard ["--image", "--firmware", "--sector-size", "--output"].contains(key),
              values[key] == nil, i < args.count, !args[i].hasPrefix("--") else { throw NS58Error.invalid(usage) }
        values[key] = args[i]; i += 1
    }
    guard let path = values["--image"], download != (values["--firmware"] != nil) else { throw NS58Error.invalid(usage) }
    let sector = values["--sector-size"].flatMap(Int.init)
    guard values["--sector-size"] == nil || sector != nil else { throw NS58Error.invalid(usage) }
    let image = try readImage(URL(fileURLWithPath: path))
    let firmware: Data
    if let path = values["--firmware"] {
        firmware = try SupportedFirmware.importFirmware(from: URL(fileURLWithPath: path))
    } else {
        print("Downloading pinned NS58 V3.7 ZIP from the existing TousLesDrivers mirror")
        firmware = try await SupportedFirmware.download()
    }
    func trace(_ e: FatImageCopy.Event) {
        print(e.operation == "SYNC" ? "SYNC" : "\(e.operation) LBA=\(e.lba) blocks=\(e.blocks)")
    }
    if compare {
        let blockSize = NS58Constants.bytesPerSector
        guard sector == nil || sector == blockSize else { throw NS58Error.invalid("NS58 planner requires 4096-byte sectors") }
        let window = Data(image.prefix(NS58SavedImage.minimumPlanByteCount))
        // Use the prototype FatFs clock for a reproducible on-disk result.
        // The app uses Date(); the compatibility step aligns all date fields.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = calendar.date(from: DateComponents(year: 2025, month: 1, day: 1)) else {
            throw NS58Error.invalid("Cannot construct comparison date")
        }
        let plan = try NS58FatFsPlanner.makeUpdatePlan(baseline: window, firmware: firmware, timestamp: date, onEvent: trace)
        if let path = values["--output"] { try saveNewImage(plan.updatedImage, to: URL(fileURLWithPath: path)) }
        for write in plan.writes {
            print("NS58 WRITE LBA=\(write.lba) blocks=\(write.bytes.count / blockSize) bytes=\(write.bytes.count) SHA256=\(NS58FAT12.sha256(write.bytes))")
        }
        print("NS58 PLANS IDENTICAL")
        return
    }
    let result = try FatImageCopy.copy(image: image, sectorSize: sector, name: NS58Constants.firmwareName,
                                       contents: firmware, onEvent: trace)
    if let path = values["--output"] { try saveNewImage(result.bytes, to: URL(fileURLWithPath: path)) }
    print("Volume label: \(result.volumeLabel)")
    print("Verified after FatFs remount: \(firmware.count) bytes; SHA-256 \(NS58FAT12.sha256(firmware))")
    print("IMAGE COPY PASS — no USB commands, no controller installation")
}

do { try await run() } catch {
    FileHandle.standardError.write(Data("ERROR: \(error)\n".utf8))
    exit(1)
}
