import AppKit

/// The normal update path. Device actions and their safety checks stay in App.
@MainActor
enum UpdaterWindowView {
    static let initialSize = NSSize(width: 580, height: 390)

    static func make(
        controllerStatus: NSTextField, connectionGuide: NSTextField,
        modelPicker: NSPopUpButton, inspect: NSButton, release: NSButton, modelConfirmation: NSButton,
        firmwareStatus: NSTextField, officialDownload: NSButton, importFirmware: NSButton,
        progress: NSProgressIndicator, outcome: NSTextField,
        reinstall: NSButton, firmwareLibrary: NSButton
    ) -> NSView {
        let root = NSView(frame: NSRect(origin: .zero, size: initialSize))
        controllerStatus.font = .systemFont(ofSize: 23, weight: .semibold)
        connectionGuide.font = .systemFont(ofSize: 14)
        connectionGuide.textColor = .labelColor
        let content = column([
            controllerStatus, connectionGuide, outcome,
            row([modelPicker, inspect]), modelConfirmation,
            firmwareStatus, row([officialDownload, importFirmware, reinstall])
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

        let footer = row([firmwareLibrary, NSView(), progress, release])
        let divider = NSBox()
        divider.boxType = .separator
        let layout = column([scroller, divider, footer], spacing: 12)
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
}

private final class TopAlignedDocument: NSView {
    override var isFlipped: Bool { true }
}
