//
//  SimpleXApp.swift
//  Shared
//
//  Created by Evgeny Poberezkin on 17/01/2022.
//
// Spec: spec/architecture.md

import SwiftUI
import OSLog
import os
import SimpleXChat

let logger = Logger()

@main
// Spec: spec/architecture.md#SimpleXApp
struct SimpleXApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var chatModel = ChatModel.shared
    @ObservedObject var alertManager = AlertManager.shared

    @Environment(\.scenePhase) var scenePhase
    @State private var enteredBackgroundAuthenticated: TimeInterval? = nil

    init() {
        DispatchQueue.global(qos: .background).sync {
            haskell_init()
//            hs_init(0, nil)
        }
        UserDefaults.standard.register(defaults: appDefaults)
        setGroupDefaults()
        registerGroupDefaults()
        setDbContainer()
        BGManager.shared.register()
        NtfManager.shared.registerCategories()
    }

    var body: some Scene {
        WindowGroup {
            #if MEASURE_SHARE_MEMORY
            MeasureShareHostView()
            #else
            // contentAccessAuthenticationExtended has to be passed to ContentView on view initialization,
            // so that it's computed by the time view renders, and not on event after rendering
            ContentView(contentAccessAuthenticationExtended: !authenticationExpired())
                .environmentObject(chatModel)
                .environmentObject(AppTheme.shared)
                .onOpenURL { url in
                    // an app link can carry a secret, such as a badge code that anyone who reads it can redeem
                    logger.debug("ContentView.onOpenURL: \(isAppLink(url) ? "app link" : url.absoluteString)")
                    if AppChatState.shared.value == .active {
                        chatModel.appOpenUrl = url
                    } else {
                        chatModel.appOpenUrlLater = url
                    }
                }
                .onAppear() {
                    // Present screen for continue migration if it wasn't finished yet
                    if chatModel.migrationState != nil {
                        // It's important, otherwise, user may be locked in undefined state
                        onboardingStageDefault.set(.step1_SimpleXInfo)
                        chatModel.onboardingStage = onboardingStageDefault.get()
                    } else if kcAppPassword.get() == nil || kcSelfDestructPassword.get() == nil {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            initChatAndMigrate()
                        }
                    }
                }
// Spec: spec/architecture.md#scenePhaseHandling
                .onChange(of: scenePhase) { phase in
                    logger.debug("scenePhase was \(String(describing: scenePhase)), now \(String(describing: phase))")
                    AppSheetState.shared.scenePhaseActive = phase == .active
                    switch (phase) {
                    case .background:
                        // --- authentication
                        // see ContentView .onChange(of: scenePhase) for remaining authentication logic
                        if chatModel.contentViewAccessAuthenticated {
                            enteredBackgroundAuthenticated = ProcessInfo.processInfo.systemUptime
                        }
                        chatModel.contentViewAccessAuthenticated = false
                        // authentication ---

                        if CallController.useCallKit() && chatModel.activeCall != nil {
                            CallController.shared.shouldSuspendChat = true
                        } else {
                            suspendChat()
                            BGManager.shared.schedule()
                        }
                        NtfManager.shared.setNtfBadgeCount(chatModel.totalUnreadCountForAllUsers())
                    case .active:
                        CallController.shared.shouldSuspendChat = false
                        let appState = AppChatState.shared.value

                        if appState != .stopped {
                            startChatAndActivate {
                                if chatModel.chatRunning == true {
                                    if let ntfResponse = chatModel.notificationResponse {
                                        chatModel.notificationResponse = nil
                                        NtfManager.shared.processNotificationResponse(ntfResponse)
                                    }
                                    if appState.inactive {
                                        Task {
                                            await updateChats()
                                            if !chatModel.showCallView && !CallController.shared.hasActiveCalls() {
                                                await updateCallInvitations()
                                            }
                                            Task { await BadgeStore.shared.presentUnfinished() }
                                            if let url = chatModel.appOpenUrlLater {
                                                await MainActor.run {
                                                    chatModel.appOpenUrlLater = nil
                                                    chatModel.appOpenUrl = url
                                                }
                                            }
                                        }
                                    } else if let url = chatModel.appOpenUrlLater {
                                        chatModel.appOpenUrlLater = nil
                                        chatModel.appOpenUrl = url
                                    }
                                }
                            }
                        }
                    default:
                        break
                    }
                }
            #endif
        }
    }

    private func setDbContainer() {
// Uncomment and run once to open DB in app documents folder:
//         dbContainerGroupDefault.set(.documents)
//         v3DBMigrationDefault.set(.offer)
// to create database in app documents folder also uncomment:
//         let legacyDatabase = true
        let legacyDatabase = hasLegacyDatabase()
        if legacyDatabase, case .documents = dbContainerGroupDefault.get() {
            dbContainerGroupDefault.set(.documents)
            setMigrationState(.offer)
            logger.debug("SimpleXApp init: using legacy DB in documents folder: \(getAppDatabasePath())*.db")
        } else {
            dbContainerGroupDefault.set(.group)
            setMigrationState(.ready)
            logger.debug("SimpleXApp init: using DB in app group container: \(getAppDatabasePath())*.db")
            logger.debug("SimpleXApp init: legacy DB\(legacyDatabase ? "" : " not") present")
        }
    }

    private func setMigrationState(_ state: V3DBMigrationState) {
        if case .migrated = v3DBMigrationDefault.get() { return }
        v3DBMigrationDefault.set(state)
    }

    private func authenticationExpired() -> Bool {
        if let enteredBackgroundAuthenticated = enteredBackgroundAuthenticated {
            let delay = Double(UserDefaults.standard.integer(forKey: DEFAULT_LA_LOCK_DELAY))
            return ProcessInfo.processInfo.systemUptime - enteredBackgroundAuthenticated >= delay
        } else {
            return true
        }
    }

    private func updateChats() async {
        do {
            let chats = try await apiGetChatsAsync()
            await MainActor.run { chatModel.updateChats(chats) }
            if let id = chatModel.chatId,
               let chat = chatModel.getChat(id),
               !NtfManager.shared.navigatingToChat {
                Task { await loadChat(chat: chat, im: ItemsModel.shared, clearItems: false) }
            }
            if let ncr = chatModel.ntfContactRequest {
                await MainActor.run { chatModel.ntfContactRequest = nil }
                if case let .contactRequest(contactRequest) = chatModel.getChat(ncr.chatId)?.chatInfo {
                    Task { await acceptContactRequest(incognito: false, contactRequestId: contactRequest.apiId) }
                }
            }
        } catch let error {
            logger.error("apiGetChats: cannot update chats \(responseError(error))")
        }
    }

    private func updateCallInvitations() async {
        do {
            try await refreshCallInvitations()
        } catch let error {
            logger.error("apiGetCallInvitations: cannot update call invitations \(responseError(error))")
        }
    }
}

#if MEASURE_SHARE_MEMORY
final class MeasuredDecodes {
    private let lock = NSLock()
    private var spans: [(start: Date, end: Date)] = []
    private(set) var lines: [String] = []

    func add(_ start: Date, _ end: Date, _ line: String) {
        lock.lock()
        spans.append((start, end))
        lines.append("\(line) in \(Int(end.timeIntervalSince(start) * 1000)) ms")
        lock.unlock()
    }

    func mostAtOnce() -> Int {
        spans.map { span in spans.filter { $0.start <= span.start && span.start < $0.end }.count }.max() ?? 0
    }
}

struct MeasureShareHostView: View {
    @State private var result = "ready"
    @State private var probeFrom = ""
    private let pictures = (Bundle.main.urls(forResourcesWithExtension: nil, subdirectory: "MeasurePictures") ?? [])
        .sorted { $0.lastPathComponent < $1.lastPathComponent }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pictures, id: \.self) { url in
                Button("Picture \(url.lastPathComponent)") { share([url]) }
                    .font(.caption)
                    .accessibilityIdentifier("measure-\(url.lastPathComponent)")
            }
            Button("Set up the extension's chat") { share(["setup"]) }
                .accessibilityIdentifier("measure-setup")
            Button("Open 5 animations and decode 4 pictures at once") { openSessions() }
                .accessibilityIdentifier("measure-sessions")
            TextField("Probe slowly from MB", text: $probeFrom)
                .accessibilityIdentifier("measure-probe-from")
            Button("Probe the memory limit") { share([probeFrom.isEmpty ? "probe" : "probe from \(probeFrom)"]) }
                .accessibilityIdentifier("measure-probe")
            ScrollView {
                Text(result)
                    .font(.caption2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("measure-result")
            }
        }
        .padding()
    }

    private func openSessions() {
        result = "opening"
        let named = { (name: String) in pictures.first { $0.lastPathComponent == name } }
        let animations = Array(repeating: named("animation-1920.gif"), count: 5).compactMap { $0 }
        let stills = ["baseline-10mp.jpg", "progressive-12mp.jpg", "progressive-16mp.jpg", "rotated-12mp.jpg"].compactMap(named)
        DispatchQueue.global(qos: .userInitiated).async {
            let request = { (url: URL, id: Int) in ImageRequest(.file(url, nil, fileId: Int64(id)), maxWidth: 1290, maxHeight: 2796) }
            var lines: [String] = []
            var open: [ImageFrames] = []
            for (i, url) in animations.enumerated() {
                switch openImage(request(url, i + 1)) {
                case let .opened(frames):
                    let first = frames.nextFrame() != nil
                    lines.append("animation \(i + 1): \(frames.width)x\(frames.height), \(frames.frameCount) frames, first frame \(first ? "decoded" : "not decoded")")
                    open.append(frames)
                case .unsupported: lines.append("animation \(i + 1): unsupported")
                case .refused: lines.append("animation \(i + 1): refused")
                }
            }
            let decodes = MeasuredDecodes()
            let start = DispatchSemaphore(value: 0)
            let group = DispatchGroup()
            for (i, url) in stills.enumerated() {
                group.enter()
                Thread {
                    start.wait()
                    let began = Date()
                    let decoded = decodeImage(request(url, animations.count + i + 1))
                    decodes.add(began, Date(), "\(url.lastPathComponent): \(decoded.image.map { "decoded \(Int($0.size.width))x\(Int($0.size.height))" } ?? "\(decoded)")")
                    group.leave()
                }.start()
            }
            for _ in stills { start.signal() }
            group.wait()
            lines += decodes.lines
            let together = decodes.mostAtOnce()
            var vm = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
            let read = withUnsafeMutablePointer(to: &vm) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
            }
            let end = read == KERN_SUCCESS ? String(format: "%.3f GiB", Double(vm.max_address) / Double(1 << 30)) : "unknown"
            let text = "sessions: \(open.count) animations open with up to \(together) decodes at once, \(open.count + together) of 9, address space ends at \(end), available memory \(os_proc_available_memory() >> 20) MiB\n" + lines.joined(separator: "\n")
            open.removeAll()
            DispatchQueue.main.async {
                result = text
                NSLog("SXMEASURE host %@", text)
            }
        }
    }

    private func share(_ items: [Any]) {
        result = "presented"
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activity.completionWithItemsHandler = { type, completed, _, error in
            result = "completed \(completed), activity \(type?.rawValue ?? "none"), error \(error.map { String(describing: $0) } ?? "none")"
            NSLog("SXMEASURE host %@", result)
        }
        getTopViewController()?.present(activity, animated: true)
    }
}
#endif
