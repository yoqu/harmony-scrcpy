import Testing
@testable import HarmonyKit

@Suite("MirrorUIState")
struct MirrorUIStateTests {
    // MARK: Single start/stop button state machine

    @Test func idleWithDeviceShowsEnabledStart() {
        #expect(MirrorUIState.primaryAction(state: .idle, hasDevice: true, isBusy: false) == .start(enabled: true))
    }

    @Test func idleWithoutDeviceShowsDisabledStart() {
        #expect(MirrorUIState.primaryAction(state: .idle, hasDevice: false, isBusy: false) == .start(enabled: false))
    }

    @Test func stoppedShowsStart() {
        #expect(MirrorUIState.primaryAction(state: .stopped(reason: "x"), hasDevice: true, isBusy: false) == .start(enabled: true))
    }

    @Test func streamingShowsStop() {
        #expect(MirrorUIState.primaryAction(state: .streaming, hasDevice: true, isBusy: false) == .stop)
    }

    @Test func connectingShowsStop() {
        #expect(MirrorUIState.primaryAction(state: .connecting, hasDevice: true, isBusy: false) == .stop)
    }

    @Test func reconnectingShowsStop() {
        #expect(MirrorUIState.primaryAction(state: .reconnecting(reason: "x"), hasDevice: true, isBusy: false) == .stop)
    }

    @Test func busyWinsOverEverything() {
        #expect(MirrorUIState.primaryAction(state: .idle, hasDevice: true, isBusy: true) == .busy)
        #expect(MirrorUIState.primaryAction(state: .streaming, hasDevice: true, isBusy: true) == .busy)
    }

    // MARK: Mode status glyph

    @Test func realtimeModeGlyph() {
        let g = MirrorUIState.modeGlyph(mode: .realtime, path: .none)
        #expect(g.systemName == "bolt.fill")
        #expect(g.isAutoBadged == false)
    }

    @Test func screenshotModeGlyph() {
        let g = MirrorUIState.modeGlyph(mode: .screenshot, path: .screenshot)
        #expect(g.systemName == "camera.viewfinder")
        #expect(g.isAutoBadged == false)
    }

    @Test func autoModeReflectsActivePath() {
        let rt = MirrorUIState.modeGlyph(mode: .auto, path: .realtime)
        #expect(rt.systemName == "bolt.fill")
        #expect(rt.isAutoBadged == true)
        let ss = MirrorUIState.modeGlyph(mode: .auto, path: .screenshot)
        #expect(ss.systemName == "camera.viewfinder")
        #expect(ss.isAutoBadged == true)
    }

    @Test func autoModeIdleGlyph() {
        let g = MirrorUIState.modeGlyph(mode: .auto, path: .none)
        #expect(g.systemName == "bolt.badge.a")
        #expect(g.isAutoBadged == false)
    }

    // MARK: Repo root discovery

    @Test func repoRootFromEnvVariable() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/tmp/nowhere/app",
            env: ["HM_REPO_ROOT": "/repo"],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        #expect(root == "/repo")
    }

    @Test func repoRootWalksUpFromExecutable() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/repo/mac/.build/debug/HarmonyMirror",
            env: [:],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        #expect(root == "/repo")
    }

    @Test func repoRootEnvWithoutMarkerFallsBackToWalk() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/repo/mac/.build/debug/HarmonyMirror",
            env: ["HM_REPO_ROOT": "/elsewhere"],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        #expect(root == "/repo")
    }

    @Test func repoRootEmptyEnvIsIgnored() {
        let root = RepoLocator.findRepoRoot(
            executablePath: "/repo/mac/.build/debug/HarmonyMirror",
            env: ["HM_REPO_ROOT": ""],
            fileExists: { $0 == "/repo/scripts/install_and_run.sh" })
        #expect(root == "/repo")
    }

    @Test func repoRootNotFound() {
        #expect(RepoLocator.findRepoRoot(executablePath: "/a/b/c", env: [:], fileExists: { _ in false }) == nil)
    }

    @Test func primaryActionEnabledFlag() {
        #expect(PrimaryAction.start(enabled: true).isEnabled == true)
        #expect(PrimaryAction.start(enabled: false).isEnabled == false)
        #expect(PrimaryAction.stop.isEnabled == true)
        #expect(PrimaryAction.busy.isEnabled == false)
    }
}
