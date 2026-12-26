import AppKit
import AccessoryAccess
import IOKit
@preconcurrency import IOUSBHost
@preconcurrency import USBTransport
import NS58Core
import FatImageLab
import FirmwareDownload
import OSLog
import Darwin
import UniformTypeIdentifiers

private let logSubsystem = "net.qays.ControllerFirmwareUtility"
private let logger = Logger(subsystem: logSubsystem, category: "updater")
private let accessoryLogger = Logger(subsystem: logSubsystem, category: "accessory-events")

/// One verified, in-memory payload. The original ZIP/BIN is not reopened at
/// install time, and the app does not need persistent access to that file.
private struct SelectedFirmware {
    let id = UUID()
    let bytes: Data
    let sourceName: String
}

private struct UnsupportedControllerProfile: LocalizedError {
    let detail: String
    var errorDescription: String? { detail }
}

private struct OpenSession: @unchecked Sendable {
    let accessory: AAUSBAccessory
    let device: IOUSBHostDevice
    let transport: GUUSBTransport
    let baseline: Data
    let label: String
    let installedVersion: String?
    let installationBlockReason: String?
    let serial: String
    let attachmentGeneration: UUID
    let deviceTraceID: String
}

private final class Listener: NSObject, AAUSBAccessoryListener, @unchecked Sendable {
    private let eventLock = NSLock()
    private var sequence: UInt64 = 0

    private func deliver(_ accessory: AAUSBAccessory, connected: Bool) {
        // AccessoryAccess invokes listeners on its serial queue. Keep the hop
        // to MainActor FIFO as well; independent unstructured Tasks do not
        // establish an ordering guarantee between connection events.
        eventLock.lock()
        sequence += 1
        let eventSequence = sequence
        let sourceTime = ProcessInfo.processInfo.systemUptime
        let kind = connected ? "connect" : "disconnect"
        accessoryLogger.notice("Callback #\(eventSequence) \(kind, privacy: .public) registry=\(accessory.registryID) sourceUptime=\(sourceTime)")
        DispatchQueue.main.async {
            App.shared.accessoryEvent(accessory, connected: connected,
                sequence: eventSequence, sourceTime: sourceTime)
        }
        eventLock.unlock()
    }
    nonisolated func usbAccessoryDidConnect(_ accessory: AAUSBAccessory) {
        deliver(accessory, connected: true)
    }
    nonisolated func usbAccessoryDidDisconnect(_ accessory: AAUSBAccessory) {
        deliver(accessory, connected: false)
    }
}

@MainActor
private final class App: NSObject, NSApplicationDelegate, NSWindowDelegate {
    static let shared = App()
    private let listener = Listener()
    private var accessories: [UInt64: AAUSBAccessory] = [:]
    private var attachments = NS58AttachmentTracker()
    private var safety = NS58USBSessionSafety()
    private var modelConfirmedRegistryID: UInt64?
    private static let recoveryDefaultsKey = "NS58BlockedUSBInstances-v1"
    private static let recoveryBootKey = "NS58BlockedUSBBoot-v1"
    private let bootSessionID = App.readBootSessionID()
    private static let connectionInstructions = """
        Connect with a USB data cable. Press the rear OFF button, then hold Setting (gear) and press Home. Look for the USB icon near the macOS clock and choose Gulikit → Use with GuliKit Updater.
        """
    private static let recoveryInstructions = """
        Press the rear OFF button, then hold Setting (gear) and press Home. In the macOS USB menu, choose Use with this Mac and wait for the drive to appear, then choose Use with GuliKit Updater. Repeated clicks won’t retry this connection.
        """
    private var session: OpenSession?
    private var selectedFirmware: SelectedFirmware?
    private enum InspectionIssue { case connection, unsupportedProfile }
    private var inspectionIssue: InspectionIssue?
    private var busy = false
    private var firmwareAction: FirmwareAction?
    private enum FirmwareAction { case importing, downloading }
    private var writingRegistryID: UInt64?
    private var writesAcknowledged = false
    private var supportHistory = NS58SupportSummary.History()
    private enum USBOperation: String { case inspection, release, installation }
    private var usbOperation: USBOperation?
    private var operationRegistryID: UInt64?
    private var consoleSessionObservers: [NSObjectProtocol] = []
    private var window: NSWindow!
    private var diagnosticsWindow: NSWindow?
    private let logView = NSTextView()
    private let controllerStatus = UpdaterWindowView.text("", weight: .semibold)
    private let connectionGuide = UpdaterWindowView.text("", secondary: true)
    private let firmwareStatus = UpdaterWindowView.text("", weight: .semibold)
    private let readinessStatus = UpdaterWindowView.text("", weight: .semibold)
    private let outcomeStatus = UpdaterWindowView.text("", secondary: true)
    private let activityIndicator = NSProgressIndicator()
    private let modelConfirmation = NSButton(checkboxWithTitle: "The rear model label says NS58 (Elves 2), not NS59 (Elves 2 Pro).", target: nil, action: nil)
    private let copyLogButton = NSButton(title: "Copy Full Log", target: nil, action: nil)
    private let copySummaryButton = NSButton(title: "Copy Support Summary", target: nil, action: nil)
    private let inspectButton = NSButton(title: "Inspect Controller", target: nil, action: nil)
    private let resetInspectButton = NSButton(title: "Reset USB Transport Once…", target: nil, action: nil)
    private let fileButton = NSButton(title: "Import Firmware…", target: nil, action: nil)
    private let officialDownloadButton = NSButton(title: "Open GuliKit Download", target: nil, action: nil)
    private let downloadButton = NSButton(title: "Get Verified Mirror Copy", target: nil, action: nil)
    private let updateButton = NSButton(title: "Reinstall 3.7…", target: nil, action: nil)
    private let releaseButton = NSButton(title: "Disconnect from App", target: nil, action: nil)
    private let catalogButton = NSButton(title: "Firmware Library…", target: nil, action: nil)
    private let diagnosticsButton = NSButton(title: "Diagnostics…", target: nil, action: nil)
    private let previewUI: Bool = {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("--preview-ui")
        #else
        false
        #endif
    }()
    private var firmwareMessage: String?
    private var installOutcome = NS58InstallOutcome.none
    private var listenerFailure = false
    private lazy var catalog = FirmwareCatalogWindowController { [weak self] message in self?.log(message) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        var restored: [UInt64: NS58USBSessionSafety.Reason] = [:]
        for (key, value) in UserDefaults.standard.dictionary(forKey: Self.recoveryDefaultsKey) ?? [:] {
            if let registryID = UInt64(key), let text = value as? String,
               let reason = NS58USBSessionSafety.Reason(rawValue: text) {
                restored[registryID] = reason
            }
        }
        safety = NS58USBSessionSafety(restoring: restored,
            savedBootSessionID: UserDefaults.standard.string(forKey: Self.recoveryBootKey),
            currentBootSessionID: bootSessionID)
        let menu = NSMenu()
        let appMenu = NSMenuItem()
        menu.addItem(appMenu)
        appMenu.submenu = NSMenu()
        appMenu.submenu?.addItem(withTitle: "Quit GuliKit Updater", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let help = NSMenuItem()
        menu.addItem(help)
        help.submenu = NSMenu(title: "Help")
        for (title, action) in [("Open GuliKit Download", #selector(openOfficialFirmwarePage)),
                               ("Firmware Library…", #selector(showFirmwareCatalog)),
                               ("Diagnostics…", #selector(showDiagnostics)),
                               ("Copy Support Summary", #selector(copySupportSummary))] {
            help.submenu?.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        NSApp.helpMenu = help.submenu
        NSApp.mainMenu = menu
        let bounds = NSRect(origin: .zero, size: UpdaterWindowView.initialSize)
        let style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable, .resizable]
        if previewUI {
            // A floating preview can be checked at its intended size without
            // changing system window tiling or the installed app.
            let panel = NSPanel(contentRect: bounds, styleMask: style.union(.utilityWindow),
                backing: .buffered, defer: false)
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            window = panel
        } else {
            window = NSWindow(contentRect: bounds, styleMask: style, backing: .buffered, defer: false)
        }
        window.title = previewUI ? "Controller Firmware Utility — UI Preview" : "Controller Firmware Utility"
        window.delegate = self
        window.isReleasedWhenClosed = false
        for (button, action) in [(inspectButton, #selector(inspect)), (fileButton, #selector(chooseFirmware)),
            (resetInspectButton, #selector(resetTransportAndInspect)),
            (modelConfirmation, #selector(confirmPhysicalModel)), (copyLogButton, #selector(copyLog)),
            (copySummaryButton, #selector(copySupportSummary)), (officialDownloadButton, #selector(openOfficialFirmwarePage)),
            (downloadButton, #selector(downloadFirmware)), (updateButton, #selector(update)),
            (releaseButton, #selector(releaseController)), (catalogButton, #selector(showFirmwareCatalog)),
            (diagnosticsButton, #selector(showDiagnostics))] {
            button.target = self; button.action = action
        }
        for button in [inspectButton, releaseButton, fileButton, officialDownloadButton, catalogButton, diagnosticsButton, updateButton] {
            button.bezelStyle = .rounded
        }
        inspectButton.toolTip = "Reads controller information. Does not install firmware."
        copyLogButton.toolTip = "May include device identifiers and filenames. Prefer the support summary for sharing."
        activityIndicator.style = .spinning
        activityIndicator.controlSize = .small
        activityIndicator.isDisplayedWhenStopped = false
        activityIndicator.setAccessibilityLabel("Operation in progress")
        logView.isEditable = false
        logView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        logView.setAccessibilityLabel("Technical diagnostic log")
        window.contentView = UpdaterWindowView.make(controllerStatus: controllerStatus, connectionGuide: connectionGuide,
            inspect: inspectButton, release: releaseButton, modelConfirmation: modelConfirmation,
            firmwareStatus: firmwareStatus, officialDownload: officialDownloadButton, importFirmware: fileButton,
            readiness: readinessStatus, progress: activityIndicator, outcome: outcomeStatus,
            reinstall: updateButton, firmwareLibrary: catalogButton, diagnostics: diagnosticsButton)
        window.contentMinSize = NSSize(width: 540, height: 490)
        window.defaultButtonCell = nil
        refreshButtons()
        window.contentView?.layoutSubtreeIfNeeded()
        window.setContentSize(bounds.size)
        window.center(); window.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true)
        if previewUI {
            log("UI preview: no USB listener registered. Initial window: \(Int(window.frame.width)) × \(Int(window.frame.height)) pt.")
            return
        }
        catalog.startAutomaticCheck()
        // AccessoryAccess documents logical disconnect/reconnect around
        // console-session transitions. Observe public workspace events without
        // collecting identities or changing lock/sleep settings. These events
        // are not a complete screen-lock detector.
        for name in [NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.sessionDidResignActiveNotification] {
            consoleSessionObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name, object: nil, queue: nil
            ) { notification in
                logger.notice("Console session event \(notification.name.rawValue, privacy: .public) sourceUptime=\(ProcessInfo.processInfo.systemUptime)")
            })
        }
        log("macOS 27 AccessoryAccess listener starting (33fa:ff02 only).")
        let criteria = AAUSBAccessoryMatchingCriteria(deviceMatchingCriteria: .init(vendorID: 0x33fa, productID: 0xff02))
        Task {
            do {
                let existing = try await AAUSBAccessoryManager.shared.registerListener(listener, matchingCriteria: [criteria])
                supportHistory.record(.listenerRegistered)
                log("Listener registered. Matching accessories: \(existing.count).")
                for accessory in existing { connected(accessory) }
            } catch {
                supportHistory.record(.listenerFailed)
                listenerFailure = true
                log("USB listener could not start: \(error)")
                refreshButtons()
            }
        }
        if ProcessInfo.processInfo.arguments.contains("--diagnose") {
            Task { try? await Task.sleep(for: .seconds(8)); NSApp.terminate(nil) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window.makeKeyAndOrderFront(nil)
        return false
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === window, usbOperation != nil else { return true }
        NSSound.beep()
        return false
    }
    func windowDidResize(_ notification: Notification) {
        if previewUI, let resized = notification.object as? NSWindow {
            log("UI preview window resized to \(Int(resized.frame.width)) × \(Int(resized.frame.height)) pt.")
        }
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if let usbOperation {
            let alert = NSAlert()
            alert.messageText = "USB \(usbOperation.rawValue) is in progress"
            alert.informativeText = "Wait for this USB operation to finish before quitting. Closing an in-flight transfer can leave the controller's protocol state uncertain."
            alert.addButton(withTitle: "Keep Waiting")
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }
    func applicationWillTerminate(_ notification: Notification) {
        session?.transport.close()
        session?.accessory.close { _ in }
    }
    func log(_ text: String) {
        logger.notice("\(text, privacy: .public)")
        print(text)
        logView.textStorage?.append(NSAttributedString(string: Date().ISO8601Format() + " " + text + "\n"))
        logView.scrollToEndOfDocument(nil)
    }
    private static func readBootSessionID() -> String? {
        var size = 0
        guard sysctlbyname("kern.bootsessionuuid", nil, &size, nil, 0) == 0,
              size > 1, size < 128 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &size, nil, 0) == 0 else { return nil }
        return buffer.withUnsafeBufferPointer { pointer in
            pointer.baseAddress.flatMap { String(validatingCString: $0) }
        }
    }
    @objc func copyLog() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(logView.string, forType: .string)
    }
    private var supportActivity: NS58SupportSummary.Activity {
        switch usbOperation {
        case .inspection: .inspecting
        case .release: .releasing
        case .installation: .installing
        case nil: busy ? .preparingFirmware : .idle
        }
    }
    @objc private func copySupportSummary() {
        let inspection: NS58SupportSummary.Inspection = session.map {
            .passed(version: $0.installedVersion, baselineMatched: $0.installationBlockReason == nil)
        } ?? .none
        let recoveryReason = accessories.count == 1
            ? accessories.values.first.flatMap { safety.reason(for: $0.registryID) } : nil
        let summary = NS58SupportSummary.render(os: ProcessInfo.processInfo.operatingSystemVersion,
            appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
            candidateCount: accessories.count, activity: supportActivity, inspection: inspection,
            modelConfirmed: modelConfirmation.state == .on, firmwareVerified: selectedFirmware != nil,
            installEnabled: updateButton.isEnabled, recoveryReason: recoveryReason, history: supportHistory)
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setString(summary, forType: .string) {
            log("Support summary copied (filtered state; full log not copied).")
        }
    }
    @objc private func showFirmwareCatalog() { catalog.present() }
    @objc private func openOfficialFirmwarePage() {
        if NSWorkspace.shared.open(SupportedFirmware.officialPage) {
            log("Opened the official GuliKit Elves 2 (NS58) firmware page. No controller operation.")
        } else {
            let alert = NSAlert()
            alert.messageText = "Couldn’t open the GuliKit website"
            alert.informativeText = "Open this address in your browser:\n\(SupportedFirmware.officialPage.absoluteString)"
            alert.addButton(withTitle: "OK")
            alert.beginSheetModal(for: window)
        }
    }
    @objc private func showDiagnostics() {
        if let diagnosticsWindow { diagnosticsWindow.makeKeyAndOrderFront(nil); return }
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 690, height: 440),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        panel.title = "Controller Diagnostics"
        panel.isReleasedWhenClosed = false
        panel.contentMinSize = NSSize(width: 550, height: 320)
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        logView.frame = NSRect(origin: .zero, size: NSSize(width: 640, height: 250))
        logView.autoresizingMask = [.width]
        logView.isVerticallyResizable = true
        logView.isHorizontallyResizable = false
        logView.textContainer?.widthTracksTextView = true
        logView.textContainerInset = NSSize(width: 8, height: 8)
        scroll.documentView = logView
        let stack = UpdaterWindowView.column([
            UpdaterWindowView.text("For troubleshooting", weight: .semibold),
            UpdaterWindowView.text("Share the support summary first. The full log may include device identifiers and file details.", secondary: true),
            UpdaterWindowView.row([copySummaryButton, copyLogButton]),
            scroll,
            UpdaterWindowView.row([resetInspectButton, downloadButton]),
            UpdaterWindowView.text("The reset is a one-time diagnostic, not part of a normal install. The optional mirror is a third-party copy verified against the expected NS58 3.7 file.", secondary: true)
        ], spacing: 10)
        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 18),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -18),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -18),
            scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 95)
        ])
        panel.contentView = content
        diagnosticsWindow = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        logView.scrollToEndOfDocument(nil)
    }
    @objc func confirmPhysicalModel() {
        guard !busy, let opened = session,
              safety.reason(for: opened.accessory.registryID) == nil else { return }
        modelConfirmedRegistryID = modelConfirmation.state == .on ? opened.accessory.registryID : nil
        log(modelConfirmedRegistryID == nil ? "Physical model confirmation cleared."
            : "User confirmed the physical label says NS58 / Elves 2. This is not USB auto-detection.")
        refreshButtons()
    }
    private func requireFreshSession(_ registryID: UInt64, reason: NS58USBSessionSafety.Reason) {
        safety.requireFreshSession(registryID, reason: reason)
        let saved = Dictionary(uniqueKeysWithValues: safety.blockedSessions.map { (String($0.key), $0.value.rawValue) })
        if let bootSessionID {
            UserDefaults.standard.set(saved, forKey: Self.recoveryDefaultsKey)
            UserDefaults.standard.set(bootSessionID, forKey: Self.recoveryBootKey)
        } else {
            log("Boot namespace unavailable; recovery gate is active in this app instance but cannot be restored across relaunch.")
        }
        if modelConfirmedRegistryID == registryID { modelConfirmedRegistryID = nil }
        let effectiveReason = safety.reason(for: registryID) ?? reason
        supportHistory.record(.recoveryRequired(effectiveReason))
        let guidance = usbOperation == .installation
            ? "Installation is still in progress: keep the controller connected and wait for completion. No retry is permitted."
            : Self.recoveryInstructions
        log("USB instance \(registryID) is consumed/blocked: \(effectiveReason.explanation) \(guidance)")
    }
    private func failUSB(_ error: Error, registryID: UInt64, reason: NS58USBSessionSafety.Reason) {
        requireFreshSession(registryID, reason: reason)
        if reason == .inspectionFailed {
            inspectionIssue = error is UnsupportedControllerProfile ? .unsupportedProfile : .connection
        }
        fail(error)
    }
    func fail(_ error: Error) {
        if firmwareAction == .downloading {
            firmwareMessage = "Couldn’t get a verified mirror copy. Open GuliKit Download and import the official 3.7 file instead."
        } else if firmwareAction == .importing {
            firmwareMessage = "Couldn’t verify a firmware file. Import the official Elves 2 (NS58) 3.7 ZIP or BIN. Nothing was written to the controller."
        } else if usbOperation == .installation {
            installOutcome = .notice("Update not confirmed. Don’t retry in the same session. Check whether the controller starts normally, then use Diagnostics to copy a support summary.")
        }
        usbOperation = nil; operationRegistryID = nil; firmwareAction = nil; busy = false
        log("ERROR: \(error)"); refreshButtons()
    }
    func refreshButtons() {
        let candidate = accessories.count == 1 ? accessories.values.first : nil
        let recoveryReason = candidate.flatMap { safety.reason(for: $0.registryID) }
        let currentGeneration = candidate.flatMap { attachments.generation(for: $0.registryID) }
        let versionCheck = currentGeneration == session?.attachmentGeneration
            ? installOutcome.check(for: currentGeneration) : nil
        inspectButton.isEnabled = candidate.map {
            safety.canInspect(registryID: $0.registryID, busy: busy, hasClaim: session != nil,
                candidateCount: accessories.count, previouslyWrote: writingRegistryID == $0.registryID)
        } ?? false
        resetInspectButton.isEnabled = inspectButton.isEnabled
        fileButton.isEnabled = !busy
        downloadButton.isEnabled = !busy
        updateButton.isEnabled = session.map {
            safety.canInstall(registryID: $0.accessory.registryID, busy: busy, hasClaim: true,
                hasFirmware: selectedFirmware != nil, modelConfirmed: modelConfirmedRegistryID == $0.accessory.registryID,
                baselineValidated: $0.installationBlockReason == nil,
                previouslyWrote: writingRegistryID == $0.accessory.registryID, candidateCount: accessories.count)
        } ?? false
        updateButton.bezelColor = updateButton.isEnabled ? .controlAccentColor : nil
        releaseButton.isEnabled = !busy && session != nil
        modelConfirmation.isEnabled = !busy && session != nil && recoveryReason == nil && accessories.count == 1
        modelConfirmation.state = session != nil && modelConfirmedRegistryID == session?.accessory.registryID ? .on : .off
        modelConfirmation.isHidden = session == nil
        releaseButton.isHidden = session == nil
        if busy { activityIndicator.startAnimation(nil) } else { activityIndicator.stopAnimation(nil) }
        connectionGuide.stringValue = ""
        if usbOperation == .installation {
            controllerStatus.stringValue = "Installing on the checked controller"
            connectionGuide.stringValue = "Keep the USB cable connected. Don’t turn off the controller or put the Mac to sleep."
        } else if usbOperation == .inspection {
            controllerStatus.stringValue = "Reading the controller…"
            connectionGuide.stringValue = "Allow access if macOS asks. Inspection does not install firmware."
        } else if usbOperation == .release {
            controllerStatus.stringValue = "Disconnecting the controller from the app…"
        } else if listenerFailure {
            controllerStatus.stringValue = "The app couldn’t start USB access"
            connectionGuide.stringValue = "Quit and open the app again. If this continues, copy a support summary from Diagnostics."
        } else if accessories.count > 1 {
            controllerStatus.stringValue = "More than one updater is attached"
            connectionGuide.stringValue = "Leave one controller attached to this app. No install can start with multiple devices attached."
        } else if inspectionIssue == .unsupportedProfile {
            controllerStatus.stringValue = "This controller’s updater isn’t supported"
            connectionGuide.stringValue = "Its USB details don’t match the Elves 2 profile this build was tested with. Check the rear model label and use the official instructions for your model."
        } else if let recoveryReason {
            controllerStatus.stringValue = recoveryReason == .released ? "Controller disconnected from the app" : "Start a fresh controller connection"
            connectionGuide.stringValue = Self.recoveryInstructions
        } else if let versionCheck {
            controllerStatus.stringValue = versionCheck.headline
            connectionGuide.stringValue = versionCheck.guidance
        } else if let opened = session {
            controllerStatus.stringValue = "Firmware reported by the controller: \(opened.installedVersion ?? "Unknown")"
            connectionGuide.stringValue = "Check the model on the rear label. The USB connection can’t confirm it for you."
        } else if inspectionIssue == .connection {
            controllerStatus.stringValue = "Couldn’t read the controller"
            connectionGuide.stringValue = Self.recoveryInstructions
        } else if candidate != nil {
            controllerStatus.stringValue = "An updater is attached"
            connectionGuide.stringValue = "Select Inspect Controller to read its firmware version. This won’t write anything."
        } else {
            controllerStatus.stringValue = "Waiting for a controller in update mode"
            connectionGuide.stringValue = Self.connectionInstructions
        }
        connectionGuide.isHidden = connectionGuide.stringValue.isEmpty
        if firmwareAction == .importing {
            firmwareStatus.stringValue = "Checking the firmware file…"
        } else if firmwareAction == .downloading {
            firmwareStatus.stringValue = "Downloading and checking the mirror copy…"
        } else if let selectedFirmware {
            firmwareStatus.stringValue = "Verified file: Elves 2 (NS58) 3.7 · \(selectedFirmware.sourceName)"
        } else if let firmwareMessage {
            firmwareStatus.stringValue = firmwareMessage
        } else {
            firmwareStatus.stringValue = "No firmware file selected"
        }
        if usbOperation == .installation {
            if installOutcome != .none {
                readinessStatus.stringValue = "Finishing the USB session…"
            } else if writesAcknowledged {
                readinessStatus.stringValue = "Transfer finished. Waiting up to 60 seconds for the controller to power itself off."
            } else {
                readinessStatus.stringValue = "Preparing and sending firmware. Keep the controller connected."
            }
        } else if busy {
            readinessStatus.stringValue = "Reinstall is unavailable until the current step finishes."
        } else if accessories.count > 1 {
            readinessStatus.stringValue = "Attach only one controller before you continue."
        } else if inspectionIssue == .unsupportedProfile {
            readinessStatus.stringValue = "Reinstall is unavailable. Nothing was written to this controller."
        } else if recoveryReason != nil {
            readinessStatus.stringValue = "Reconnect in update mode before this app can inspect the controller again."
        } else if let writingRegistryID, accessories[writingRegistryID] != nil {
            readinessStatus.stringValue = "This connection already attempted an install. Don’t repeat it in the same session."
        } else if session == nil {
            readinessStatus.stringValue = "Inspect the controller to find out whether this build can reinstall its firmware."
        } else if session?.installationBlockReason != nil {
            readinessStatus.stringValue = "This controller’s firmware or updater format isn’t supported for installation. Use the official instructions; this app won’t write to it."
        } else if let completion = versionCheck?.completion, modelConfirmedRegistryID == nil {
            readinessStatus.stringValue = completion
        } else if modelConfirmedRegistryID != session?.accessory.registryID {
            readinessStatus.stringValue = "Confirm the rear model label says NS58."
        } else if selectedFirmware == nil {
            readinessStatus.stringValue = "Import the official NS58 3.7 ZIP or BIN to continue."
        } else {
            readinessStatus.stringValue = "3.7 is already installed. Leave it as is unless you need to reinstall."
        }
        let message = installOutcome.message(showRestart: usbOperation != .inspection && inspectionIssue == nil)
        outcomeStatus.stringValue = message ?? ""
        outcomeStatus.isHidden = message == nil
        catalog.setNS58Observation(version: session?.installedVersion, label: session?.label,
            physicalModelConfirmed: session != nil && modelConfirmedRegistryID == session?.accessory.registryID)
    }
    func accessoryEvent(_ accessory: AAUSBAccessory, connected: Bool,
        sequence: UInt64, sourceTime: TimeInterval) {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
            IORegistryEntryIDMatching(accessory.registryID))
        let physicallyPresent = service != IO_OBJECT_NULL
        if physicallyPresent { IOObjectRelease(service) }
        supportHistory.record(.accessoryChanged(assigned: connected, registryPresent: physicallyPresent,
            activity: supportActivity))
        let delay = (ProcessInfo.processInfo.systemUptime - sourceTime) * 1000
        log("Accessory event #\(sequence) \(connected ? "connect" : "disconnect") "
            + "deliveryDelayMs=\(String(format: "%.1f", delay)) "
            + "phase=\(usbOperation?.rawValue ?? "idle") physicalRegistryPresent=\(physicallyPresent)")
        if connected { self.connected(accessory) } else { disconnected(accessory) }
    }
    func connected(_ accessory: AAUSBAccessory) {
        do { _ = try NS58UpdaterDescriptor(validating: accessory.deviceDescriptorData) }
        catch {
            accessories.removeValue(forKey: accessory.registryID)
            attachments.detach(registryID: accessory.registryID)
            modelConfirmedRegistryID = nil
            log("Updater descriptor rejected: \(error)"); refreshButtons(); return
        }
        let newAttachment = attachments.generation(for: accessory.registryID) == nil
        accessories[accessory.registryID] = accessory
        attachments.attach(registryID: accessory.registryID)
        if newAttachment {
            modelConfirmedRegistryID = nil
            if safety.reason(for: accessory.registryID) == nil, !busy, session == nil {
                inspectionIssue = nil
            }
        }
        log("GuliKit updater profile candidate attached, registry \(accessory.registryID).")
        if let reason = safety.reason(for: accessory.registryID) {
            log("Same USB instance remains blocked after attachment: \(reason.explanation)")
        }
        refreshButtons()
    }
    func disconnected(_ accessory: AAUSBAccessory) {
        if (usbOperation == .inspection && operationRegistryID == accessory.registryID)
            || session?.accessory.registryID == accessory.registryID {
            requireFreshSession(accessory.registryID, reason: .ownershipLost)
        }
        if modelConfirmedRegistryID == accessory.registryID { modelConfirmedRegistryID = nil }
        accessories.removeValue(forKey: accessory.registryID)
        attachments.detach(registryID: accessory.registryID)
        if writingRegistryID == accessory.registryID {
            // This notification may also mean the person detached the accessory
            // from this app. The worker checks physical registry disappearance.
            log("Accessory detached from app during update; checking physical USB state.")
        } else if session?.accessory.registryID == accessory.registryID {
            // Established sessions have no USB worker outside the update branch.
            session?.transport.close(); session = nil
        }
        log("USB accessory disconnected, registry \(accessory.registryID).")
        refreshButtons()
    }
    @objc func inspect() {
        beginInspection(resetTransport: false)
    }
    @objc func resetTransportAndInspect() {
        guard !busy, session == nil, accessories.count == 1,
              let accessory = accessories.values.first,
              let generation = attachments.generation(for: accessory.registryID),
              safety.reason(for: accessory.registryID) == nil else { return }
        let alert = NSAlert()
        alert.messageText = "Reset the NS58 mass-storage transport once?"
        alert.informativeText = "Sends one USB mass-storage class reset, clears the IN and OUT endpoint halts, then inspects the controller. No firmware or disk writes are sent. This is not a USB device/port reset. Stops on any failure; no automatic retry."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Reset Once & Inspect")
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard !busy, session == nil, accessories.count == 1,
              accessories.values.first?.registryID == accessory.registryID,
              attachments.isCurrent(registryID: accessory.registryID, generation: generation),
              safety.reason(for: accessory.registryID) == nil else {
            log("Transport reset cancelled: the confirmed attachment changed. No reset sent.")
            return
        }
        beginInspection(resetTransport: true)
    }
    private func beginInspection(resetTransport: Bool) {
        guard !busy, session == nil, accessories.count == 1, let accessory = accessories.values.first,
              let generation = attachments.generation(for: accessory.registryID) else { return }
        guard safety.canInspect(registryID: accessory.registryID, busy: busy, hasClaim: session != nil,
            candidateCount: accessories.count, previouslyWrote: writingRegistryID == accessory.registryID) else { return }
        inspectionIssue = nil
        usbOperation = .inspection
        operationRegistryID = accessory.registryID
        supportHistory.record(.inspectionStarted(resetRequested: resetTransport))
        busy = true; refreshButtons(); log("Requesting exclusive USB access; approve the macOS prompt.")
        if resetTransport { log("Explicit one-shot BOT transport initialization requested; no firmware writes.") }
        Task {
            do {
                let device = try await accessory.open(serviceQueue: nil)
                supportHistory.record(.exclusiveClaimGranted)
                let deviceTraceID = GUUSBTransport.traceDeviceLifetime(device)
                let mode = resetTransport ? "explicit transport initialization and inspection" : "read-only inspection"
                log("Exclusive USB claim granted, device trace \(deviceTraceID). Opening the NS58 mass-storage interface for \(mode).")
                do {
                    guard attachments.isCurrent(registryID: accessory.registryID, generation: generation) else {
                        throw NS58Error.invalid("Accessory ownership changed while requesting access; no inspection commands sent")
                    }
                    let opened = try await Task.detached { () throws -> OpenSession in
                        let serialRef = IORegistryEntryCreateCFProperty(device.ioService, "USB Serial Number" as CFString,
                            kCFAllocatorDefault, 0)?.takeRetainedValue()
                        guard let serial = serialRef as? String, serial == NS58UpdaterDescriptor.validatedSerial else {
                            throw UnsupportedControllerProfile(detail: "USB serial does not match the validated test-unit profile; this is not automatic model detection")
                        }
                        let transport: GUUSBTransport
                        do { transport = try GUUSBTransport(device: device) }
                        catch { throw NS58Error.invalid("Opening the USB mass-storage interface failed: \(error)") }
                        do {
                            if resetTransport { try transport.resetBulkOnlyTransport() }
                            let capacity = try transport.readCapacity()
                            guard capacity == Data([0,0,0,118,0,0,16,0]) else {
                                throw UnsupportedControllerProfile(detail: "Unexpected NS58 SCSI capacity")
                            }
                            let baseline = try transport.readBlocks(atLBA: 0, count: 23)
                            let observation = try NS58VersionProbe.inspect(baseline)
                            let installationBlockReason: String?
                            do {
                                _ = try NS58FAT12.inspectBaseline(baseline)
                                installationBlockReason = nil
                            } catch {
                                // Successfully reading an older/unrecognized
                                // label is not a USB transport failure. Keep
                                // the existing writer strictly unavailable.
                                installationBlockReason = String(describing: error)
                            }
                            return OpenSession(accessory: accessory, device: device, transport: transport,
                                baseline: baseline, label: observation.volumeLabel, installedVersion: observation.version,
                                installationBlockReason: installationBlockReason, serial: serial,
                                attachmentGeneration: generation, deviceTraceID: deviceTraceID)
                        } catch { transport.close(); throw error }
                    }.value
                    guard attachments.isCurrent(registryID: accessory.registryID, generation: generation) else {
                        opened.transport.close()
                        throw NS58Error.invalid("Accessory ownership changed during inspection; stale result discarded")
                    }
                    session = opened
                    supportHistory.record(.inspectionPassed)
                    installOutcome.acceptInspection(registryID: accessory.registryID, generation: generation,
                        candidateCount: accessories.count, version: opened.installedVersion,
                        baselineMatched: opened.installationBlockReason == nil)
                    writingRegistryID = nil
                    log("USB CLAIM + BOT READ PASS: 119 × 4096 bytes; FAT label \(opened.label); strict installation baseline=\(opened.installationBlockReason == nil).")
                    if let reason = opened.installationBlockReason {
                        log("Read-only observation retained; Install remains disabled: \(reason). This is not classified as a transport failure.")
                    }
                    usbOperation = nil; operationRegistryID = nil; busy = false; refreshButtons()
                } catch {
                    do {
                        try await accessory.close()
                        log("Inspection failure cleanup: accessory close returned.")
                    } catch {
                        log("Inspection failure cleanup: accessory close failed: \(error)")
                    }
                    throw error
                }
            } catch {
                supportHistory.record(.inspectionFailed)
                failUSB(error, registryID: accessory.registryID, reason: .inspectionFailed)
            }
        }
    }
    @objc func chooseFirmware() {
        guard !busy else { return }
        busy = true; refreshButtons()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false; panel.allowsMultipleSelection = false
        // BIN files can have a dynamic UTType on macOS. The importer, not
        // Finder's inferred type, validates the extension and contents.
        if let bin = UTType(filenameExtension: "bin") { panel.allowedContentTypes = [.zip, bin] }
        panel.message = "Choose the GuliKit Elves 2 (NS58) 3.7 ZIP or the BIN inside it. Import does not install anything."
        panel.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else {
            busy = false; refreshButtons(); return
        }
        selectedFirmware = nil
        firmwareMessage = nil
        firmwareAction = .importing
        refreshButtons()
        Task {
            do {
                let bytes = try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    return try SupportedFirmware.importFirmware(from: url)
                }.value
                selectedFirmware = SelectedFirmware(bytes: bytes, sourceName: url.lastPathComponent)
                log("Local import verified: SHA-256 matches the supported NS58 V3.7 BIN.")
                firmwareAction = nil; busy = false; refreshButtons()
            } catch { fail(error) }
        }
    }
    @objc func downloadFirmware() {
        guard !busy else { return }
        selectedFirmware = nil
        firmwareMessage = nil
        firmwareAction = .downloading
        busy = true; refreshButtons()
        log("Downloading supported V3.7 from TousLesDrivers. Package and BIN hashes are pinned.")
        Task {
            do {
                let caches = try FileManager.default.url(for: .cachesDirectory, in: .userDomainMask,
                    appropriateFor: nil, create: true)
                let directory = caches.appendingPathComponent("NS58-V3.7", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let cached = directory.appendingPathComponent(NS58Constants.firmwareName)
                let firmware: Data
                if FileManager.default.fileExists(atPath: cached.path) {
                    firmware = try SupportedFirmware.importFirmware(from: cached)
                } else {
                    firmware = try await SupportedFirmware.download()
                    _ = try SupportedFirmware.saveVerified(firmware, in: directory)
                }
                selectedFirmware = SelectedFirmware(bytes: firmware, sourceName: "third-party mirror")
                log("Supported V3.7 BIN verified and selected. Inspect the controller and confirm its physical NS58 label before Install.")
                firmwareAction = nil; busy = false; refreshButtons()
            } catch { fail(error) }
        }
    }
    @objc func releaseController() {
        guard let opened = session, !busy else { return }
        // Reclaim after close is experimentally unreliable. Keep that cycle in
        // the separate non-flashing repro, not in the ordinary install workflow.
        requireFreshSession(opened.accessory.registryID, reason: .released)
        // Invalidate readiness before closing. A failed accessory release must
        // never leave Install enabled on a transport that is already closed.
        session = nil; usbOperation = .release; operationRegistryID = opened.accessory.registryID
        busy = true; refreshButtons()
        log("USB release begin, device trace \(opened.deviceTraceID).")
        opened.transport.close()
        Task {
            do {
                try await opened.accessory.close()
                log("Accessory close returned; completing device-client teardown, trace \(opened.deviceTraceID).")
                // AA close invalidates the old device. Explicit destroy is
                // documented as idempotent; complete it before allowing another
                // claim rather than relying on later ARC/framework cleanup.
                // Never perform this blocking call in a completion handler.
                await Task.detached { opened.device.destroy() }.value
                log("Device-client teardown returned, trace \(opened.deviceTraceID).")
                usbOperation = nil; operationRegistryID = nil; busy = false
                log("Controller released. Start a fresh update-mode session before reconnecting.")
                refreshButtons()
            } catch {
                failUSB(error, registryID: opened.accessory.registryID, reason: .releaseFailed)
            }
        }
    }
    @objc func update() {
        guard let opened = session, let selection = selectedFirmware,
              safety.canInstall(registryID: opened.accessory.registryID, busy: busy, hasClaim: true,
                hasFirmware: true, modelConfirmed: modelConfirmedRegistryID == opened.accessory.registryID,
                baselineValidated: opened.installationBlockReason == nil,
                previouslyWrote: writingRegistryID == opened.accessory.registryID,
                candidateCount: accessories.count) else { return }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Reinstall firmware 3.7 on your Elves 2?"
        alert.informativeText = "The controller already reports 3.7. Confirm its rear label says NS58, not NS59. Keep the cable connected and the Mac awake until the result appears. The controller may power off on its own; don’t turn it off yourself."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Reinstall Once").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        guard session?.accessory.registryID == opened.accessory.registryID,
              safety.canInstall(registryID: opened.accessory.registryID, busy: busy, hasClaim: true,
                hasFirmware: selectedFirmware?.id == selection.id, modelConfirmed: modelConfirmedRegistryID == opened.accessory.registryID,
                baselineValidated: opened.installationBlockReason == nil,
                previouslyWrote: writingRegistryID == opened.accessory.registryID,
                candidateCount: accessories.count),
              attachments.isCurrent(registryID: opened.accessory.registryID,
                  generation: opened.attachmentGeneration) else {
            let message = "Reinstall cancelled because the controller, firmware file, or connection changed. No firmware was written."
            installOutcome = .notice(message)
            log(message); refreshButtons()
            return
        }
        do {
            let firmware = selection.bytes
            try NS58FAT12.verifyFirmware(firmware, filename: NS58Constants.firmwareName)
            installOutcome = .none
            busy = true; usbOperation = .installation; writingRegistryID = opened.accessory.registryID
            operationRegistryID = opened.accessory.registryID
            requireFreshSession(opened.accessory.registryID, reason: .updateAttempted)
            writesAcknowledged = false; refreshButtons()
            log("Preparing NS58 update in memory; both FatFs write buffers must match the original planner.")
            Task {
                do {
                    try await Task.detached {
                        // Re-read under the same exclusive claim immediately before writing.
                        try NS58InstallTransaction.run(firmware: firmware, read: { lba, blocks in
                            try opened.transport.readBlocks(atLBA: lba, count: blocks)
                        }, write: { lba, bytes in
                            try opened.transport.writeBlocks(atLBA: lba, data: bytes)
                        }) { event in
                            // FatFs sector callbacks are RAM-only; keep their
                            // verbose trace in the virtual tool, not USB logs.
                            guard !event.phase.hasPrefix("fatfs-") else { return }
                            let lba = event.lba.map(String.init) ?? "-"
                            let bytes = event.bytes.map(String.init) ?? "-"
                            let sha = event.sha256 ?? "-"
                            let micros = event.elapsedMicroseconds ?? 0
                            logger.info("NS58 install \(event.phase, privacy: .public) LBA=\(lba, privacy: .public) bytes=\(bytes, privacy: .public) SHA256=\(sha, privacy: .public) elapsed_us=\(micros)")
                        }
                    }.value
                    writesAcknowledged = true
                    refreshButtons()
                    supportHistory.record(.writesAcknowledged)
                    log("Both BOT writes acknowledged. Waiting up to 60 seconds for physical USB disconnect.")
                    var disappeared = false
                    for _ in 0..<120 {
                        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                            IORegistryEntryIDMatching(opened.accessory.registryID))
                        if service == IO_OBJECT_NULL { disappeared = true; break }
                        IOObjectRelease(service)
                        try? await Task.sleep(for: .milliseconds(500))
                    }
                    installOutcome = .afterAcknowledgedWrites(registryID: opened.accessory.registryID,
                        disappeared: disappeared)
                    supportHistory.record(.updateObservation(registryDisappeared: disappeared))
                    if let message = installOutcome.message() { log(message) }
                    refreshButtons()
                    opened.transport.close()
                    try? await opened.accessory.close()
                    session = nil; usbOperation = nil; operationRegistryID = nil; busy = false; refreshButtons()
                } catch {
                    // Close only after the transfer worker returned; never race a pipe request.
                    opened.transport.close()
                    try? await opened.accessory.close()
                    session = nil
                    supportHistory.record(.installFailed)
                    fail(NS58Error.invalid("Transfer failed; update unconfirmed: \(error). Reconnect before another attempt."))
                }
            }
        } catch {
            installOutcome = .notice("The firmware file didn’t pass the final check. Nothing was written. Import the official NS58 3.7 file again.")
            selectedFirmware = nil
            fail(error)
        }
    }
}

@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.dropFirst().contains("--virtual-ns58") {
            #if DEBUG
            exit(NS58VirtualDiagnostics.run(arguments: Array(CommandLine.arguments.dropFirst())))
            #else
            FileHandle.standardError.write(Data("Virtual NS58 diagnostics require a Debug build.\n".utf8))
            exit(64)
            #endif
        }
        let app = NSApplication.shared
        app.delegate = App.shared
        app.run()
    }
}
