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
}
