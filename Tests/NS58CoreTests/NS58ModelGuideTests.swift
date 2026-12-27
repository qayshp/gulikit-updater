import Foundation
import Testing
@testable import NS58Core

struct NS58ModelGuideTests {
    @Test
    func onlyExplicitCodesSuggestLibraryPages() {
        #expect(NS58ModelGuide.Label.ns58.catalogID == "ns58-main")
        #expect(NS58ModelGuide.Label.ns59.catalogID == "ns59-main")
        #expect(NS58ModelGuide.Label.undecided.catalogID == nil)
        #expect(NS58ModelGuide.Label.other.catalogID == nil)
    }

    @Test
    func noAttachmentCannotPreselectAModel() {
        var guide = NS58ModelGuide()
        let next = UUID()
        guide.select(.ns58, for: nil)
        guide.select(.ns58, for: next)

        #expect(guide.label == .undecided)
        #expect(!guide.allowsInspection(of: nil))
        guide.track(singleAttachment: next)
        #expect(!guide.allowsInspection(of: next))
    }

    @Test(arguments: [NS58ModelGuide.Label.undecided, .ns59, .other])
    func changingAwayFromNS58BlocksInspection(_ choice: NS58ModelGuide.Label) {
        var guide = NS58ModelGuide()
        let current = UUID()
        guide.track(singleAttachment: current)
        guide.select(.ns58, for: current)
        #expect(guide.allowsInspection(of: current))
        #expect(!guide.allowsInspection(of: nil))
        #expect(!guide.allowsInspection(of: UUID()))

        guide.select(choice, for: current)
        #expect(guide.label == choice)
        #expect(!guide.allowsInspection(of: current))
    }

    @Test
    func replacementClearsChoiceAndIgnoresLateSelections() {
        var guide = NS58ModelGuide()
        let previous = UUID()
        let current = UUID()
        guide.track(singleAttachment: previous)
        guide.select(.ns58, for: previous)
        guide.track(singleAttachment: current)
        guide.select(.ns58, for: previous)

        #expect(guide.label == .undecided)
        #expect(!guide.allowsInspection(of: previous))
        #expect(!guide.allowsInspection(of: current))

        guide.select(.ns58, for: current)
        guide.select(.other, for: previous)
        #expect(guide.allowsInspection(of: current))
    }

    @Test
    func multipleControllersRequireANewChoiceEvenIfTheOriginalRemains() {
        var guide = NS58ModelGuide()
        let original = UUID()
        guide.track(singleAttachment: original)
        guide.select(.ns58, for: original)

        guide.track(singleAttachment: nil) // Two candidates, no single target.
        guide.select(.ns58, for: original)
        #expect(guide.label == .undecided)
        #expect(!guide.allowsInspection(of: original))

        guide.track(singleAttachment: original)
        #expect(!guide.allowsInspection(of: original))
        guide.select(.ns58, for: original)
        #expect(guide.allowsInspection(of: original))
    }

    @Test
    func duplicateNotificationPreservesChoiceButReconnectWithSameRegistryIDDoesNot() {
        var tracker = NS58AttachmentTracker()
        var guide = NS58ModelGuide()
        let original = tracker.attach(registryID: 42)
        guide.track(singleAttachment: original)
        guide.select(.ns58, for: original)
        guide.track(singleAttachment: tracker.attach(registryID: 42))
        #expect(guide.allowsInspection(of: original))

        tracker.detach(registryID: 42)
        guide.track(singleAttachment: nil)
        #expect(!guide.allowsInspection(of: original))
        let reconnected = tracker.attach(registryID: 42)
        guide.track(singleAttachment: reconnected)
        guide.select(.ns58, for: original)
        #expect(guide.label == .undecided)
        #expect(!guide.allowsInspection(of: reconnected))
    }
}
