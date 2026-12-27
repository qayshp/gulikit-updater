import AppKit
import FirmwareCatalog

/// Advisory-only browser of official release announcements. It has no USB,
/// firmware-download, or installation dependency and cannot enable Install.
@MainActor
final class FirmwareCatalogWindowController: NSWindowController {
    private let service: FirmwareCatalogService
    private let report: @MainActor (String) -> Void
    private let modelPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let modelTitle = NSTextField(wrappingLabelWithString: "")
    private let component = NSTextField(wrappingLabelWithString: "")
    private let publishedVersion = NSTextField(wrappingLabelWithString: "")
    private let publishedNote = NSTextField(wrappingLabelWithString: "")
    private let controllerVersion = NSTextField(wrappingLabelWithString: "")
    private let controllerNote = NSTextField(wrappingLabelWithString: "")
    private let comparison = NSTextField(wrappingLabelWithString: "")
    private let installSupport = NSTextField(wrappingLabelWithString: "")
    private let checkButton = NSButton(title: "Check Versions", target: nil, action: nil)
    private let officialButton = NSButton(title: "Open GuliKit Download Page", target: nil, action: nil)
    private let progress = NSTextField(wrappingLabelWithString: "")
    private let spinner = NSProgressIndicator()
    private var results: [String: FirmwareCatalogCheck] = [:]
    private var checking = false
    private var checksCompleted = 0
    private var started = false
    private var installedVersion: String?
    private var installedLabel: String?
    private var physicalModelConfirmed = false
    private var freshnessTimer: Timer?

    init(report: @escaping @MainActor (String) -> Void) {
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("FirmwareCatalog", isDirectory: true)
            .appendingPathComponent("official-release-observations.json")
        service = FirmwareCatalogService(cacheURL: cache)
        self.report = report
        super.init(window: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func createWindow() {
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 545),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        panel.title = "Firmware Versions & Official Downloads"
        panel.isReleasedWhenClosed = false
        let title = NSTextField(labelWithString: "Find firmware for your controller")
        title.font = .systemFont(ofSize: 24, weight: .semibold)
        let scope = NSTextField(wrappingLabelWithString:
            "Match the model on the back of your controller. You don’t need to plug it in to check GuliKit’s website.")
        modelPicker.addItem(withTitle: "Choose a controller model…")
        for entry in FirmwareCatalog.entries {
            modelPicker.addItem(withTitle: "\(modelName(for: entry)) · \(entry.componentLabel)")
        }
        modelPicker.target = self; modelPicker.action = #selector(selectionChanged)
        modelPicker.setAccessibilityLabel("Controller model and firmware type")
        modelPicker.setContentHuggingPriority(.defaultLow, for: .horizontal)
        modelPicker.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        checkButton.target = self; checkButton.action = #selector(checkNow)
        checkButton.toolTip = "Check GuliKit’s website for all models in this list."
        checkButton.setContentHuggingPriority(.required, for: .horizontal)
        checkButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        officialButton.target = self; officialButton.action = #selector(openOfficialPage)
        officialButton.image = NSImage(systemSymbolName: "arrow.up.right.square", accessibilityDescription: nil)
        officialButton.imagePosition = .imageTrailing
        officialButton.bezelColor = .controlAccentColor
        modelTitle.font = .systemFont(ofSize: 18, weight: .semibold)
        comparison.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        for label in [scope, component, publishedNote, controllerNote, installSupport, progress] {
            label.textColor = .secondaryLabelColor
        }
        for label in [publishedVersion, controllerVersion] {
            label.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
            label.isSelectable = true
        }

        let introduction = verticalStack([title, scope], spacing: 6, fullWidth: [scope])
        let pickerRow = NSStackView(views: [modelPicker, checkButton])
        pickerRow.spacing = 10
        pickerRow.alignment = .centerY
        let heading = verticalStack([modelTitle, component], spacing: 3, fullWidth: [modelTitle, component])
        let published = versionColumn("GuliKit release", value: publishedVersion, note: publishedNote)
        let installed = versionColumn("On your controller", value: controllerVersion, note: controllerNote)
        publishedVersion.setAccessibilityLabel("GuliKit release version")
        controllerVersion.setAccessibilityLabel("Installed controller version")
        let versions = NSStackView(views: [published, installed])
        versions.alignment = .top
        versions.distribution = .fillEqually
        versions.spacing = 24
        let support = verticalStack([comparison, installSupport], spacing: 5, fullWidth: [comparison, installSupport])
        let browserNote = NSTextField(wrappingLabelWithString:
            "Opens gulikit.com in your browser. Choose the matching download there and complete any verification on the website.")
        browserNote.textColor = .secondaryLabelColor
        let download = verticalStack([officialButton, browserNote], spacing: 7, fullWidth: [browserNote])

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        let status = NSStackView(views: [spinner, progress])
        status.spacing = 8
        status.alignment = .centerY
        progress.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spinner.setAccessibilityLabel("Checking GuliKit’s website")

        let rule = NSBox()
        rule.boxType = .separator
        let stack = verticalStack([introduction, pickerRow, rule, heading, versions, support, download, status],
            spacing: 15, fullWidth: [introduction, pickerRow, rule, heading, versions, support, download, status])
        guard let content = panel.contentView else { return }
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 26),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -26),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -24),
        ])
        panel.contentMinSize = NSSize(width: 620, height: 500)
        modelPicker.nextKeyView = checkButton
        checkButton.nextKeyView = officialButton
        officialButton.nextKeyView = modelPicker
        panel.initialFirstResponder = modelPicker
        panel.center()
        window = panel
        freshnessTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.window?.isVisible == true else { return }
                self.refresh() // Expire advice even if the window is left open.
            }
        }
        refresh()
    }

    private func verticalStack(_ views: [NSView], spacing: CGFloat, fullWidth: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in fullWidth { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    private func versionColumn(_ title: String, value: NSTextField, note: NSTextField) -> NSStackView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        label.textColor = .secondaryLabelColor
        return verticalStack([label, value, note], spacing: 4, fullWidth: [value, note])
    }

    private func modelName(for entry: FirmwareCatalogEntry) -> String {
        entry.modelCodes == [entry.displayName] ? entry.displayName
            : "\(entry.displayName) (\(entry.modelCodes.joined(separator: ", ")))"
    }

    func present(model: String?) {
        // init(window: nil) has no nib to load, so showWindow does not
        // construct this programmatic window. Reuse it after closing.
        if window == nil { createWindow() }
        if let model, let index = FirmwareCatalog.entries.firstIndex(where: { $0.id == model }) {
            modelPicker.selectItem(at: index + 1)
        } else {
            modelPicker.selectItem(at: 0)
        }
        refresh()
        window?.makeKeyAndOrderFront(nil)
        refreshAll(force: false) // Cache/backoff applies when reopened days later.
    }

    func setNS58Observation(version: String?, label: String?, physicalModelConfirmed: Bool) {
        installedVersion = version; installedLabel = label
        self.physicalModelConfirmed = physicalModelConfirmed
        if window != nil { refresh() }
    }

    func startAutomaticCheck() {
        guard !started else { return }
        started = true
        refreshAll(force: false)
    }

    @objc private func selectionChanged() { refresh() }
    @objc private func checkNow() { refreshAll(force: true) }
    private var selection: FirmwareCatalogEntry? {
        let index = modelPicker.indexOfSelectedItem - 1
        return FirmwareCatalog.entries.indices.contains(index) ? FirmwareCatalog.entries[index] : nil
    }

    @objc private func openOfficialPage() {
        guard let entry = selection else { return }
        let page = officialPage(for: entry)
        if NSWorkspace.shared.open(page) {
            report("Opened official firmware page for \(entry.id): \(page.absoluteString). Browser handles package download/CAPTCHA; no controller operation.")
        } else { report("Could not open official firmware page for \(entry.id).") }
    }

    private func officialPage(for entry: FirmwareCatalogEntry) -> URL {
        // Keep navigation within official article URLs, never the file link
        // from inside an article or a source supplied by arbitrary input.
        if let page = results[entry.id]?.sourceURL, FirmwareCatalogService.isOfficialArticleURL(page) {
            return page
        }
        return entry.officialPage
    }

    private func refreshAll(force: Bool) {
        guard !checking else { return }
        checking = true
        checksCompleted = 0
        spinner.startAnimation(nil)
        if window != nil { refresh() }
        report("Official release metadata check START; \(FirmwareCatalog.entries.count) model/component records. No payload download or USB operation.")
        Task {
            // Sequential and bounded; entries sharing a page are coalesced by
            // the service. Do not flood the site with parallel launch requests.
            for entry in FirmwareCatalog.entries {
                results[entry.id] = await service.cachedCheck(entry: entry, now: Date())
            }
            if window != nil { refresh() }
            var failures = 0
            var limited = 0
            for entry in FirmwareCatalog.entries {
                let result = await service.check(entry: entry, force: force, now: Date())
                results[entry.id] = result
                checksCompleted += 1
                if result.failure != nil { failures += 1 }
                if result.discoveryWarning != nil { limited += 1 }
                report("Release metadata \(entry.id): \(result.status), version=\(result.latestVersion?.rawValue ?? "unknown"), source=\(result.source).")
                if let failure = result.failure { report("Release metadata \(entry.id) refresh failed: \(failure)") }
                if let warning = result.discoveryWarning { report("Release metadata \(entry.id) coverage limited: \(warning)") }
                if window != nil { refresh() }
            }
            checking = false
            spinner.stopAnimation(nil)
            report("Official release metadata check END; unavailable/failed records=\(failures), limited listing coverage=\(limited). Installation policy unchanged.")
            if window != nil { refresh() }
        }
    }

    private func refresh() {
        checkButton.isEnabled = !checking
        progress.stringValue = checking
            ? "Checking GuliKit’s website… \(checksCompleted) of \(FirmwareCatalog.entries.count)"
            : "Version checks don’t download firmware or change your controller."
        officialButton.isEnabled = selection != nil
        guard let entry = selection else {
            modelTitle.stringValue = "Choose a controller model"
            for field in [component, publishedNote, controllerNote, comparison, installSupport] {
                field.stringValue = ""
            }
            publishedVersion.stringValue = "—"
            controllerVersion.stringValue = "—"
            publishedNote.toolTip = nil
            officialButton.toolTip = nil
            return
        }
        let current = results[entry.id]
        let now = Date()
        modelTitle.stringValue = modelName(for: entry)
        component.stringValue = switch entry.component {
        case .main: "Main firmware"
        case .bluetooth: "Bluetooth firmware only · not the main controller version"
        case .package: "Main + Bluetooth package · a package version, not a version for either component"
        }
        publishedVersion.stringValue = current?.latestVersion?.rawValue ?? entry.bundledVersion.rawValue
        publishedNote.stringValue = releaseNote(for: entry, result: current, now: now)
        publishedNote.toolTip = current?.failure ?? current?.discoveryWarning
        officialButton.toolTip = officialPage(for: entry).absoluteString

        if entry.id != "ns58-main" {
            controllerVersion.stringValue = "Not checked"
            controllerNote.stringValue = "This app does not read the installed version for this entry."
            comparison.stringValue = "Official downloads and instructions only"
            installSupport.stringValue = "Installation for this entry hasn’t been validated in this app. Follow GuliKit’s instructions."
            return
        }

        installSupport.stringValue = "This app only reinstalls 3.7 on a matching Elves 2 (NS58) already running 3.7. It can’t upgrade older versions."
        if let installedVersion {
            controllerVersion.stringValue = installedVersion
            controllerNote.stringValue = installedLabel.map { "Read from the controller: \($0)" } ?? "Read from the controller"
            if !physicalModelConfirmed {
                comparison.stringValue = "Confirm NS58 on the back before comparing versions."
            } else {
                comparison.stringValue = switch current?.advice(installed: installedVersion, now: now) ?? .unknown {
                case .newerAvailable: "GuliKit lists a newer main firmware release."
                case .upToDate: "Your version matches the latest release we could verify."
                case .installedNewer: "Your version is newer than the listing. No downgrade suggested."
                case .unknown: "No current comparison. Open GuliKit’s page to confirm."
                }
            }
        } else if let installedLabel {
            controllerVersion.stringValue = "Unknown"
            controllerNote.stringValue = "The controller’s label (\(installedLabel)) did not contain a recognizable version."
            comparison.stringValue = "No version comparison available."
        } else {
            controllerVersion.stringValue = "Not checked"
            controllerNote.stringValue = "Check your Elves 2 in the main window to read its version."
            comparison.stringValue = "Read your controller’s version to compare it."
        }
    }

    private func releaseNote(for entry: FirmwareCatalogEntry, result: FirmwareCatalogCheck?, now: Date) -> String {
        let checked = result?.checkedAt?.formatted(date: .abbreviated, time: .shortened)
        if result?.isCurrent(at: now) == true, let checked {
            return "Checked on GuliKit’s website · \(checked)"
        }
        if result?.discoveryWarning != nil {
            return "Website check was incomplete. Confirm on GuliKit’s page."
        }
        if result?.failure != nil, let checked {
            return "Couldn’t refresh. Last website check: \(checked)"
        }
        if let checked {
            return "Older website check · \(checked)"
        }
        let reviewed = entry.bundledReviewedAt.formatted(date: .abbreviated, time: .omitted)
        if result?.failure != nil {
            return "Couldn’t check the website. Built-in reference · \(reviewed)"
        }
        return "Built-in reference · \(reviewed) · Not checked live"
    }
}
