import Foundation
import SwiftUI

// Extracted from AIChatView.onAppear to give this logic its own type-check
// context. The original onAppear closure grew large enough that the Swift
// constraint solver exhausted its budget (surfaced as a misleading
// "unable to type-check this expression in reasonable time"). Splitting the
// session-load decision tree into a small method keeps each function body
// well under the solver budget. No behavior change.

private let minisLogger = AppLogger(category: "MinisURL")

extension AIChatView {
    @MainActor
    func handleAppearSessionLoad(cached: CachedViewModel) {
        if let sessionId = self.sessionId {
            if cached.isNew || (vm.messages.isEmpty && !vm.isLoadingSession) {
                // Load session if: (a) VM is freshly created, or (b) cache hit but messages
                // are empty — this can happen on iOS 16 where NavigationStack may recreate
                // @StateObject unexpectedly, causing isNew=false but an empty VM.
                let loadSid = sessionId ?? "nil"
                let isNew = cached.isNew
                let msgCount = vm.messages.count
                let m = String(format: "🔄SESSION AIChatView.onAppear loading session %@ isNew=%@ msgs=%@", loadSid, String(describing: isNew), String(describing: msgCount))
                minisLogger.info(m)
                // [T-ios-session-coldload-listsessions-block] .userInitiated
                // so the actual session-open work wins the serialized
                // ChatStore actor queue over background sidebar-refresh
                // listSessions() scans that would otherwise starve it.
                Task(priority: .userInitiated) {
                    // Phase A: auto-repair any sortOrder / legacy marker anomalies
                    // before loading. Cheap no-op if the session is healthy.
                    _ = await ChatStore.shared.repairSessionIfNeeded(sessionId: sessionId)
                    await vm.loadSession()
                }
            } else if vm.messages.isEmpty && vm.isLoadingSession {
                // iOS 16 edge case: a previous view instance started loadSession()
                // but this view appeared before it completed. Wait for it to finish,
                // then reload if messages are still empty (objectWillChange may have
                // fired between old and new CachedViewModel subscriptions).
                let logSid = sessionId ?? "nil"
                minisLogger.info("🔄SESSION AIChatView.onAppear WAITING for in-flight load session=\(logSid)")
                Task {
                    // Wait for the in-flight load to complete (poll at short intervals)
                    for _ in 0..<20 {
                        try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
                        if !vm.isLoadingSession { break }
                    }
                    // If messages are still empty after the load completed, retry
                    if vm.messages.isEmpty && !vm.isLoadingSession {
                        let logSid = sessionId ?? "nil"
                        minisLogger.warning("🔄SESSION AIChatView.onAppear RETRY load — messages still empty after in-flight load for \(logSid)")
                        await vm.loadSession()
                    }
                }
            } else {
                let reuseStart = CFAbsoluteTimeGetCurrent()
                let cachedBusy = vm.isProcessing
                let cachedCount = vm.messages.count
                let busyStr = String(cachedBusy)
                let countStr = String(cachedCount)
                let logSid = sessionId ?? "nil"
                let m = String(format: "🔄SESSION AIChatView.onAppear REUSING cached vm for %@ isProcessing=%@ msgs=%@", logSid, busyStr, countStr)
                minisLogger.info(m)
                // Remount minis for this session (in case another session took over)
                vm.mountMinis(for: sessionId)
                // While the user was off this view, an iCloud / LAN
                // sync may have landed new messages (or applied a
                // tombstone). reloadMessagesFromDB internally compares
                // SQLite count + max(sort_order) + (id, sort_order)
                // hash against the VM's last-known baseline and only
                // re-renders on diff. Skip when isProcessing — the
                // active stream owns messages right now and a reload
                // would clobber the in-flight assistant turn.
                if !vm.isProcessing && !vm.isCompacting {
                    Task { @MainActor in await vm.reloadMessagesFromDB(reason: "AIChatView.onAppear-reuse") }
                }
                vm.consumeDeferredSnapshotIfNeeded()
                let mountElapsed = (CFAbsoluteTimeGetCurrent() - reuseStart) * 1000
                // Cached VM already has messages — trigger scroll-to-bottom
                // since isLoadingSession won't transition and its onChange won't fire.
                if !vm.messages.isEmpty {
                    vm.forceScrollToBottom.send()
                }
                let totalElapsed = (CFAbsoluteTimeGetCurrent() - reuseStart) * 1000
                let totalStr = String(format: "%.1f", totalElapsed)
                let mountStr = String(format: "%.1f", mountElapsed)
                let msgCount = vm.messages.count
                let m = String(format: "[SessionLoad] %@ — REUSE: %@ms [mount: %@ | msgs: %@]", logSid, totalStr, mountStr, String(describing: msgCount))
                minisLogger.info(m)
            }
        } else {
            minisLogger.info("🔄SESSION AIChatView.onAppear nil sessionId — draft mode")
            // Draft session — auto-focus input for immediate typing
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard !hasOverlayPresented, canRunDelayedComposerFocus("draft") else { return }
                inputFocused = true
            }
        }
    }

    @MainActor
    func handleAppear(cached: CachedViewModel) {
        wireComposerActions()
        // [OpenMinis#433] Back on screen with a page popped off it: this
        // new chat is in use again, so no other new chat may take it.
        ViewModelCache.shared.unparkNewChat(vm)
        // [T-always-on] This is the chat on screen now.
        AlwaysOnController.shared.chatAppeared(key: vm.sessionId ?? vm.draftId)
        let sinceInit = (CFAbsoluteTimeGetCurrent() - AIChatViewModel.onAppearTimestamp) * 1000
        let sinceStr = String(format: "%.0f", sinceInit)
        let isNew = cached.isNew
        let msgCount = vm.messages.count
        let msg = String(format: "[SessionLoad] onAppear T+%@ms isNew=%@ msgs=%@", sinceStr, String(describing: isNew), String(describing: msgCount))
        minisLogger.info(msg)
        // [T-inputbar-stale-across-reentry] Re-arm the leading-edge seed on
        // EVERY appear. AIChatView is keyed `.id(sessionId)` in ContentView,
        // so re-entering the SAME session reuses the same SwiftUI identity
        // and its @State survives — `inputBarHeight` keeps whatever (possibly
        // wrong) value it last held, and because `didSeedInputBarHeight` is
        // still true the synchronous seed never re-fires. If the composer's
        // geometry doesn't change on re-entry, onGeometryChange emits no new
        // callback either, so nothing ever reconciles it: a too-tall height
        // survives indefinitely across re-renders. Clearing the flag makes
        // the next (guaranteed) geometry callback re-seed authoritatively.
        didSeedInputBarHeight = false
        inputBarHeightDebounce?.cancel()
        inputBarHeightDebounce = nil
        AppLogger(category: "InputBarLayout").info("inputBarHeight re-arm seed on appear (was \(inputBarHeight))")
        vm.sessionId = sessionId
        vm.draftId = draftId
        vm.remoteDeviceId = remoteDeviceId
        vm.initialGroupId = initialGroupId
        // Snapshot total session count once so the New-Chat onboarding
        // grid only appears for first-time users (no prior sessions).
        // [T-ios-session-coldload-listsessions-block] Use the bare
        // COUNT(*) query, NOT listSessions().count — the latter ran 4
        // un-indexable parts_json LIKE subqueries per session (~0.5s cold
        // on a 100k-message DB) and, on the serialized ChatStore actor,
        // head-of-line-blocked the loadSession() dispatched below, which
        // was the reported ~3s cold-open stall. The comment used to claim
        // "single SQLite COUNT" — now the code actually does one.
        if totalSessionCount == nil {
            Task.detached(priority: .utility) {
                let count = await ChatStore.shared.sessionCount()
                await MainActor.run { totalSessionCount = count }
            }
        }
        // [T-minisurl-wrong-active-session] This view (plus the onChange
        // below) is the ONLY writer of activeSessionId: the global means
        // "session whose chat UI is frontmost", and relative minis://
        // resolution depends on it. Background flows (RPC, share, sync)
        // used to write it from loadSession()/ensureSessionReturningId()
        // and steal resolution out from under the visible session.
        if let sessionId { AIChatViewModel.activeSessionId = sessionId }
        vm.ensureKernelBooted()
        handleAppearSessionLoad(cached: cached)
        let sid = sessionId ?? "nil"
        let bufVer = shareCoordinator.bufferVersion
        let hasBuf = shareCoordinator.pendingShareBuffer != nil
        let msg = String(format: "[Share] AIChatView.onAppear: sessionId=%@ bufferVersion=%@ hasBuffer=%@", sid, String(describing: bufVer), String(describing: hasBuf))
        minisLogger.info(msg)
        injectPendingShareIfNeeded()
        injectPendingTransferIfNeeded()
        isChatViewVisible = true
        pageLeaveLatch.markAppeared()
        // [T-crash-breadcrumbs] Which page is on screen - a hash, never the title.
        let crumbChat = "chat:" + CrashBreadcrumbs.hash8(vm.sessionId ?? vm.draftId ?? "draft")
        CrashBreadcrumbs.record("page.show", detail: crumbChat)
        CrashBreadcrumbs.setSlot("page", value: crumbChat)
        refreshTitlePillSession()
        // Notify workflow that THIS view is mounted + visible. If
        // the workflow is waiting for our session id, it will
        // transition to chatReady — our state observer below picks
        // that up and flips `showCamera`. Transient draft views
        // (sessionId=nil) won't match the workflow's target and
        // are correctly skipped.
        tryMarkWorkflowChatReady(reason: "onAppear")
    }


    @MainActor
    func handleKeyboardFrameChange(_ note: Notification) {
        guard UIDevice.current.userInterfaceIdiom == .pad,
              let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        // Keyboard frames are in screen coordinates; with Stage Manager the
        // window is smaller than the screen, so compare with the screen.
        let screen = (note.object as? UIScreen)
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        guard let bounds = screen?.bounds else { return }
        let undocked = KeyboardDockRules.isUndocked(keyboardFrame: frame, screenBounds: bounds)
        if undocked != keyboardUndocked {
            keyboardUndocked = undocked
            let kbDesc = undocked ? "undocked/floating — composer stays put" : "docked or hidden — normal avoidance"
            AppLogger(category: "InputBarLayout").info("[FloatingKeyboard] keyboard \(kbDesc) frame=\(frame) screen=\(bounds)")
        }
    }


    @MainActor
    func handleScenePhase(_ phase: ScenePhase) {
        if phase == .active {
            // [T-voice-inputbar-fg-stale-debounce] iOS changes safe area
            // insets while backgrounded, causing onGeometryChange to fire
            // with shifted geometry. That measurement spawns a debounce
            // Task carrying stale height. Cancel it so the stale value
            // never lands. The post-foreground onGeometryChange re-fires
            // with the correct geometry and enters a fresh debounce.
            // NOTE: do NOT reset didSeedInputBarHeight here. The seed path
            // is synchronous (no debounce) so it would capture a mid-
            // animation frame if the panel is expanding/collapsing when the
            // app returns to foreground — the debounce path is the correct
            // one for an already-visible view.
            inputBarHeightDebounce?.cancel()
            inputBarHeightDebounce = nil
            // [T-voice-inputbar-collapse-selfheal] …EXCEPT when the composer
            // has stopped reporting geometry altogether, which is the one
            // state the note above cannot cover.
            //
            // Device 2026-08-18 01:29 (iPhone 17 Pro, no lock, no manual app
            // switch): a transcript landed and collapsed the panel band in a
            // single frame (transcriptContentHeight 262→42, an intermediate
            // panel frame reaching y=1119 on an 874pt window). The system
            // then drove six inactive↔active cycles in 20s on its own
            // (snapshot / audio-session interruption right after
            // `end(.capture)`), each logging `hadResponder=true`. After
            // `inputBarHeight settled=282.0` at 01:29:15.597 the composer's
            // onGeometryChange NEVER fired again: its SwiftUI host survived
            // with alpha=1 and zero subviews (confirmed live via
            // debug.viewTree — FloatingBarHostingView nkids=0), so the whole
            // bottom of the screen was empty black with no input bar.
            //
            // Nothing could wake it: this subtree deliberately ignores the
            // keyboard safe area while the voice panel is up
            // ([T-voice-bg-fg-gap], see the .ignoresSafeArea above), so the
            // inset churn that would normally force a re-layout is filtered
            // out by design, and onGeometryChange is the ONLY writer of
            // inputBarHeight. The user's own workaround — leave the session
            // and re-enter — worked precisely because `.onAppear` re-arms
            // the seed ([T-inputbar-stale-across-reentry]); this is that
            // same recovery, applied without making the user find it.
            //
            // Re-arm only when the composer is provably not reporting: the
            // last on-screen sample disagrees with the committed height, or
            // no sample was ever recorded. In the healthy case both values
            // match and this is a no-op, so the mid-animation hazard the
            // note above warns about is not reintroduced — a re-seed can
            // only happen where the alternative is a permanently wrong (or
            // missing) bar.
            let committedH = inputBarHeight
            let latestH = latestInputBarFrameH
            let sinceReport = inputBarLastGeometryAt.map { CFAbsoluteTimeGetCurrent() - $0 } ?? -1
            if didSeedInputBarHeight,
               latestH <= 0 || abs(latestH - committedH) > 0.5 {
                didSeedInputBarHeight = false
                let reportStr = String(format: "%.1f", sinceReport)
                let m = String(format: "[voice-bgfg] scene active — composer geometry stale (committed=%@ latest=%@ lastReport=%@s ago); re-arming seed so the next callback re-measures", String(describing: committedH), String(describing: latestH), String(describing: reportStr))
                AppLogger(category: "InputBarLayout").info(m)
            }

            // [T-voice-inputbar-collapse-selfheal] Re-arming only makes the
            // seed ELIGIBLE to fire; it cannot make a host that has stopped
            // reporting geometry start again. In the observed failure that
            // host had zero subviews and emitted nothing for minutes, so
            // verify the wake-up actually happened and say so loudly when it
            // did not — this is the line that tells the next investigation
            // "the self-heal ran and was not enough" instead of leaving them
            // to re-derive it from a silent log.
            inputBarHealthProbe?.cancel()
            let probeBaseline = inputBarGeometryTick
            inputBarHealthProbe = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 900 * 1_000_000)
                guard !Task.isCancelled else { return }
                let ticked = inputBarGeometryTick != probeBaseline
                let age = inputBarLastGeometryAt.map { CFAbsoluteTimeGetCurrent() - $0 } ?? -1
                if ticked {
                    let h = latestInputBarFrameH
                    let committed = inputBarHeight
                    let m = String(format: "[InputBarHealth] OK after foreground — composer re-reported geometry (h=%@ committed=%@)", String(describing: h), String(describing: committed))
                    AppLogger(category: "InputBarLayout").info(m)
                } else {
                    let committed = inputBarHeight
                    let latest = latestInputBarFrameH
                    let ageStr = String(format: "%.1f", age)
                    let voice = voiceInputActive
                    let editing = voiceVM.isEditingTranscript
                    let seeded = didSeedInputBarHeight
                    let msg = String(format: "[InputBarHealth] STALLED — no geometry callback 900ms after foreground. committed=%@ latest=%@ lastReport=%@s ago voice=%@ editing=%@ seeded=%@. The composer host is not laying out; expect a blank bottom area. Leaving and re-entering the session rebuilds it.", String(describing: committed), String(describing: latest), ageStr, String(describing: voice), String(describing: editing), String(describing: seeded))
                    AppLogger(category: "InputBarLayout").error(msg)
                }
            }
            // [T-voice-bg-fg-gap] Foreground reseal: if we return to a
            // voice-mode-not-editing state, no responder should be armed.
            // Releasing here is a no-op when nothing is focused and clears
            // any responder UIKit resurrected during the background pass.
            if voiceInputActive && !voiceVM.isEditingTranscript {
                let keyWindow = UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows)
                    .first(where: \.isKeyWindow)
                if let keyWindow, keyWindow.endEditing(true) {
                    AppLogger(category: "InputBarLayout").info("[voice-bgfg] scene active — released a resurrected responder (voice mode, not editing)")
                }
            }
        }
        if phase != .active, voiceInputActive, !voiceVM.isEditingTranscript {
            // [T-voice-bg-fg-gap] Complete any in-flight keyboard dismissal
            // BEFORE the snapshot/suspend layout pass — but ONLY in the
            // voice-mode-not-editing state, where no responder is ever
            // legitimate (text mode keeps its focused composer across app
            // switches; edit mode keeps its editor keyboard — resigning
            // those would be a visible regression). If the edit→send
            // teardown's dismiss animation is still running when the app
            // backgrounds, iOS can freeze the window mid-dismissal with a
            // partial keyboard inset that survives into the next foreground.
            // Synchronous resign + no-animation layout guarantees the window
            // geometry is final before UIKit snapshots it.
            let keyWindow = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
                .first(where: \.isKeyWindow)
            if let keyWindow {
                let hadResponder = keyWindow.endEditing(true)
                UIView.performWithoutAnimation { keyWindow.layoutIfNeeded() }
                let phaseDesc = phase == .inactive ? "inactive" : "background"
                let responder = hadResponder
                let voice = voiceInputActive
                let editing = voiceVM.isEditingTranscript
                let msg = String(format: "[voice-bgfg] scene %@ — forced keyboard-dismiss completion (hadResponder=%@) voice=%@ editing=%@", phaseDesc, String(describing: responder), String(describing: voice), String(describing: editing))
                AppLogger(category: "InputBarLayout").info(msg)
            }
        }
        if phase != .active, speechManager.state == .recording {
            speechManager.stopRecording()
        }
    }

}
