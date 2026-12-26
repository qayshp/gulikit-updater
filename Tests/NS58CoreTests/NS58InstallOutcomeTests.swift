import Foundation
import Testing
@testable import NS58Core

struct NS58InstallOutcomeTests {
    private let original: UInt64 = 42
    private let fresh: UInt64 = 99

    @Test func freshReadReplacesRestartPromptOnlyForTheInspectedAttachment() throws {
        var attachments = NS58AttachmentTracker()
        var safety = NS58USBSessionSafety()
        let old = attachments.attach(registryID: original)
        safety.requireFreshSession(original, reason: .updateAttempted)
        attachments.detach(registryID: original)
        var outcome = NS58InstallOutcome.afterAcknowledgedWrites(registryID: original, disappeared: true)
        #expect(outcome.check(for: old) == nil)
        #expect(outcome.message()?.contains("start it normally once") == true)

        let current = attachments.attach(registryID: fresh)
        #expect(outcome.check(for: current) == nil) // reconnect alone isn't a read
        outcome.acceptInspection(registryID: fresh, generation: current,
            candidateCount: 1, version: "3.7", baselineMatched: true)
        let check = try #require(outcome.check(for: current))
        #expect(check.headline == "Firmware version verified: 3.7")
        #expect(check.guidance.contains("connected controller"))
        #expect(check.completion?.contains("No further action") == true)
        #expect(outcome.message() == nil)
        #expect(safety.reason(for: original) == .updateAttempted)
        #expect(!safety.canInstall(registryID: fresh, busy: false, hasClaim: true, hasFirmware: true,
            modelConfirmed: false, baselineValidated: true, previouslyWrote: false))

        attachments.detach(registryID: fresh)
        #expect(outcome.check(for: attachments.generation(for: fresh)) == nil)
        let later = attachments.attach(registryID: fresh)
        #expect(outcome.check(for: later) == nil)
        // A later ordinary inspection must not inherit the earlier follow-up.
        attachments.detach(registryID: fresh)
        let other = attachments.attach(registryID: 100)
        outcome.acceptInspection(registryID: 100, generation: other, candidateCount: 1,
            version: "3.7", baselineMatched: true)
        #expect(outcome.check(for: other) == nil)
    }

    @Test func ordinaryReadAndUnconfirmedTransfersDoNotBecomeVerification() {
        let generation = UUID()
        let timeout = NS58InstallOutcome.afterAcknowledgedWrites(registryID: original, disappeared: false)
        #expect(timeout.message(showRestart: false)?.contains("not confirmed") == true)
        for initial in [NS58InstallOutcome.none, .notice("Transfer failed"), timeout] {
            var outcome = initial
            outcome.acceptInspection(registryID: fresh, generation: generation,
                candidateCount: 1, version: "3.7", baselineMatched: true)
            #expect(outcome == initial)
            #expect(outcome.check(for: generation) == nil)
        }
    }

    @Test func logicalReconnectAndAmbiguousCandidatesCannotVerify() {
        for (registryID, count) in [(original, 1), (fresh, 0), (fresh, 2)] {
            let generation = UUID()
            var outcome = NS58InstallOutcome.afterAcknowledgedWrites(registryID: original, disappeared: true)
            outcome.acceptInspection(registryID: registryID, generation: generation,
                candidateCount: count, version: "3.7", baselineMatched: true)
            #expect(outcome.check(for: generation) == nil)
            #expect(outcome.message()?.contains("Couldn’t verify") == true)
        }
    }

    @Test func failedReadDoesNotVerifyOrRepeatRestartGuidanceDuringRecovery() {
        var outcome = NS58InstallOutcome.afterAcknowledgedWrites(registryID: original, disappeared: true)
        let failed = UUID()
        #expect(throws: NS58Error.self) { try NS58VersionProbe.inspect(Data()) }
        #expect(outcome.check(for: failed) == nil)
        #expect(outcome.message(showRestart: false) == nil)

        // Only a later, independently accepted read can complete the check.
        let next = UUID()
        outcome.acceptInspection(registryID: fresh, generation: next, candidateCount: 1,
            version: "3.7", baselineMatched: true)
        #expect(outcome.check(for: failed) == nil)
        #expect(outcome.check(for: next) == .verified("3.7"))
    }
}
