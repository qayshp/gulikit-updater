import AppKit

/// The normal update path. Device actions and their safety checks stay in App.
@MainActor
enum UpdaterWindowView {
    static let initialSize = NSSize(width: 660, height: 580)

    static func make(
        controllerStatus: NSTextField, connectionGuide: NSTextField,
        inspect: NSButton, release: NSButton, modelConfirmation: NSButton,
        firmwareStatus: NSTextField, officialDownload: NSButton, importFirmware: NSButton,
        readiness: NSTextField, progress: NSProgressIndicator, outcome: NSTextField,
        reinstall: NSButton, firmwareLibrary: NSButton, diagnostics: NSButton
    ) -> NSView {
        let root = NSView(frame: NSRect(origin: .zero, size: initialSize))
        let header = column([
            title("Update your controller", size: 27),
            text("GuliKit Elves 2 (NS58) • 3.7 reinstall only", weight: .semibold),
            text("This build can reinstall 3.7 on a matching controller. It can check releases for other models, but it can’t install them or upgrade from older firmware.", secondary: true)
        ], spacing: 5)

        let content = column([
            section("1", "Connect and check the controller", views: [
                controllerStatus,
                connectionGuide,
                row([inspect, release]),
                modelConfirmation
            ]),
            section("2", "Choose a firmware file", views: [
                firmwareStatus,
                text("Download the official Elves 2 (NS58) 3.7 package, then import its ZIP or BIN. Import checks the file without changing the controller.", secondary: true),
                row([officialDownload, importFirmware])
            ]),
            section("3", "Reinstall only if needed", views: [readiness, outcome])
        ], spacing: 12)

        // A flipped document keeps the first step at the top, even when the
        // viewport is taller than the content.
        let document = TopAlignedDocument()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        let scroller = NSScrollView()
        scroller.hasVerticalScroller = true
        scroller.drawsBackground = false
        scroller.setContentHuggingPriority(.defaultLow, for: .vertical)
        scroller.documentView = document
        let clip = scroller.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor)
        ])

        let footer = row([firmwareLibrary, diagnostics, NSView(), progress, reinstall])
        let divider = NSBox()
        divider.boxType = .separator
        let layout = column([header, scroller, divider, footer], spacing: 12)
        root.addSubview(layout)
        NSLayoutConstraint.activate([
            layout.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
            layout.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
            layout.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
            layout.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -16),
            scroller.heightAnchor.constraint(greaterThanOrEqualToConstant: 180),
            divider.heightAnchor.constraint(equalToConstant: 1)
        ])
        return root
    }

    static func text(_ string: String, secondary: Bool = false,
                     weight: NSFont.Weight = .regular) -> NSTextField {
        let field = NSTextField(wrappingLabelWithString: string)
        field.font = .systemFont(ofSize: 13, weight: weight)
        field.textColor = secondary ? .secondaryLabelColor : .labelColor
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        return field
    }

    static func column(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = spacing
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in views {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        return stack
    }

    static func row(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 8
        stack.detachesHiddenViews = true
        return stack
    }

    private static func title(_ string: String, size: CGFloat) -> NSTextField {
        let label = NSTextField(labelWithString: string)
        label.font = .systemFont(ofSize: size, weight: .semibold)
        return label
    }

    private static func section(_ number: String, _ name: String, views: [NSView]) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.borderColor = .separatorColor
        box.fillColor = .controlBackgroundColor
        box.borderWidth = 1
        box.cornerRadius = 11
        box.contentViewMargins = NSSize(width: 0, height: 0)
        let content = column([title("\(number). \(name)", size: 15)] + views, spacing: 7)
        guard let inside = box.contentView else { return box }
        inside.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: inside.leadingAnchor, constant: 13),
            content.trailingAnchor.constraint(equalTo: inside.trailingAnchor, constant: -13),
            content.topAnchor.constraint(equalTo: inside.topAnchor, constant: 10),
            content.bottomAnchor.constraint(equalTo: inside.bottomAnchor, constant: -10)
        ])
        return box
    }
}

private final class TopAlignedDocument: NSView {
    override var isFlipped: Bool { true }
}
