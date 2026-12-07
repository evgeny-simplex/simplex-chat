//
//  ShareModel.swift
//  SimpleX SE
//
//  Created by Levitating Pineapple on 09/07/2024.
//  Copyright © 2024 SimpleX Chat. All rights reserved.
//

import UniformTypeIdentifiers
import AVFoundation
import SwiftUI
import os
import SimpleXChat

/// Maximum size of hex encoded media previews
private let MAX_DATA_SIZE: Int64 = 14000

/// Maximum dimension (width or height) of an image, before passed for processing
private let MAX_DOWNSAMPLE_SIZE: Int64 = 2000

private func pictureMemoryMB() -> Int32 {
    #if MEASURE_SHARE_MEMORY
    MemoryMeasure.shared.record("os_proc_available_memory: \(os_proc_available_memory()) bytes")
    #endif
    let available = Int64(os_proc_available_memory())
    return available == 0 ? 0 : Int32(clamping: max(1, (available - 16 << 20) >> 20))
}

class ShareModel: ObservableObject {
    @Published var sharedContent: SharedContent?
    @Published var chats: [SEChatData] = []
    @Published var search = ""
    @Published var comment = ""
    @Published var selected: SEChatData?
    @Published var isLoaded = false
    @Published var bottomBar: BottomBar = .loadingSpinner
    @Published var errorAlert: ErrorAlert?
    @Published var hasSimplexLink = false
    @Published var alertRequiresPassword = false
    @Published var pictureAsFile: SharedContent?
    #if MEASURE_SHARE_MEMORY
    @Published var measureLog = ""
    #endif
    var networkTimeout = CFAbsoluteTimeGetCurrent()

    enum BottomBar {
        case sendButton
        case loadingSpinner
        case loadingBar(progress: Double)

        var isLoading: Bool {
            switch self {
            case .sendButton: false
            case .loadingSpinner: true
            case .loadingBar: true
            }
        }
    }

    var completion: () -> Void = {
        fatalError("completion has not been set")
    }
    
    private var itemProvider: NSItemProvider?

    var isSendDisbled: Bool { sharedContent == nil || selected == nil || isProhibited(selected) }
    
    var isLinkPreview: Bool {
        switch sharedContent {
        case .url: true
        default: false
        }
    }

    func isProhibited(_ chat: SEChatData?) -> Bool {
        if let chat, let sharedContent {
            sharedContent.prohibited(in: chat, hasSimplexLink: hasSimplexLink)
        } else { false }
    }

    var filteredChats: [SEChatData] {
        search.isEmpty
        ? filterChatsToForwardTo(chats: chats)
        : filterChatsToForwardTo(chats: chats)
            .filter { foundChat($0, search.localizedLowercase) }
    }

    func setup(context: NSExtensionContext) {
        if appLocalAuthEnabledGroupDefault.get() && !allowShareExtensionGroupDefault.get() {
            errorAlert = ErrorAlert(title: "App is locked!", message: "You can allow sharing in Your privacy / SimpleX Lock settings.")
            return
        }
        if let item = context.inputItems.first as? NSExtensionItem,
           let itemProvider = item.attachments?.first {
            self.itemProvider = itemProvider
            #if MEASURE_SHARE_MEMORY
            MemoryMeasure.shared.record("item \(itemProvider.suggestedName ?? "without a name"): \(itemProvider.registeredTypeIdentifiers.joined(separator: ", "))")
            self.completion = {
                ShareModel.CompletionHandler.isEventLoopEnabled = false
                MemoryMeasure.shared.complete(context)
            }
            if itemProvider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                _ = itemProvider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { [self] text, _ in
                    if let text = text as? String, text.hasPrefix("probe") {
                        MemoryMeasure.shared.probe(text) { MemoryMeasure.shared.complete(context) }
                    } else {
                        setup()
                    }
                }
                return
            }
            #else
            self.completion = {
                ShareModel.CompletionHandler.isEventLoopEnabled = false
                context.completeRequest(returningItems: [item]) {
                    apiSuspendChat(expired: $0)
                }
            }
            #endif
            setup()
        }
    }

    func setup(with dbKey: String? = nil) {
        // Init Chat
        Task {
            if let e = initChat(with: dbKey) {
                await MainActor.run { errorAlert = e }
            } else {
                #if MEASURE_SHARE_MEMORY
                MemoryMeasure.shared.record("chat started")
                #endif
                switch activeUser() {
                case let .failure(error):
                    await MainActor.run { errorAlert = error }
                case let .success(user):
                    #if MEASURE_SHARE_MEMORY
                    MemoryMeasure.shared.record("user \(user.profile.displayName)")
                    #endif
                    // Load Chats
                    Task { await loadChats(user) }
                    // Process Attachment
                    Task {
                        switch await getSharedContent(self.itemProvider!, user.profile) {
                        case let .success(chatItemContent):
                            #if MEASURE_SHARE_MEMORY
                            MemoryMeasure.shared.record("content ready: \(chatItemContent.measureDescription)")
                            #endif
                            await MainActor.run {
                                self.sharedContent = chatItemContent
                                self.bottomBar = .sendButton
                                if case let .text(string) = chatItemContent { comment = string }
                            }
                        case let .failure(.alert(errorAlert)):
                            await MainActor.run { self.errorAlert = errorAlert }
                        case let .failure(.pictureTooLarge(file)):
                            await MainActor.run {
                                self.pictureAsFile = file
                                self.errorAlert = ErrorAlert(
                                    title: "Picture is too large",
                                    message: "It is too large to prepare here. You can send it as a picture from SimpleX."
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    func sendPictureAsFile() {
        sharedContent = pictureAsFile
        pictureAsFile = nil
        bottomBar = .sendButton
    }

    func cancelPictureAsFile() {
        if let file = pictureAsFile?.cryptoFile { removeFile(file.filePath) }
        pictureAsFile = nil
        completion()
    }

    func loadChats(_ user: User) async {
        switch fetchChats(user) {
        case let .success(chats):
            #if MEASURE_SHARE_MEMORY
            MemoryMeasure.shared.record("chats loaded: \(chats.map(\.chatInfo.displayName).joined(separator: ", "))")
            #endif
            await MainActor.run {
                self.chats = chats
                withAnimation { isLoaded = true }
            }
        case let .failure(error):
            await MainActor.run { errorAlert = error }
        }
    }

    func send() {
        if let sharedContent, let selected {
            Task {
                await MainActor.run { self.bottomBar = .loadingSpinner }
                do {
                    SEChatState.shared.set(.sendingMessage)
                    await waitForOtherProcessesToSuspend()
                    let chatItems = try apiSendMessages(
                        chatInfo: selected.chatInfo,
                        composedMessages: [ComposedMessage(fileSource: sharedContent.cryptoFile, msgContent: sharedContent.msgContent(comment: self.comment))]
                    )
                    #if MEASURE_SHARE_MEMORY
                    MemoryMeasure.shared.record("sent to \(selected.chatInfo.displayName): \(chatItems.count) item")
                    #endif
                    if selected.chatInfo.chatType == .local {
                        completion()
                    } else {
                        // TODO batch send: share multiple items
                        if let ci = chatItems.first {
                            await MainActor.run { self.bottomBar = .loadingBar(progress: 0) }
                            if let e = await handleEvents(
                                isGroupChat: ci.chatInfo.chatType == .group,
                                isWithoutFile: sharedContent.cryptoFile == nil,
                                chatItemId: ci.chatItem.id
                            ) {
                                await MainActor.run { errorAlert = e }
                            } else {
                                completion()
                            }
                        }
                    }
                } catch {
                    if let e = error as? ErrorAlert {
                        await MainActor.run { errorAlert = e }
                    }
                }
            }
        }
    }

    private func initChat(with dbKey: String? = nil) -> ErrorAlert? {
        do {
            if hasChatCtrl() && dbKey == nil {
                try apiActivateChat()
            } else {
                resetChatCtrl() // Clears retained migration result
                registerGroupDefaults()
                haskell_init_se()
                #if MEASURE_SHARE_MEMORY
                let (_, result) = chatMigrateInit(dbKey ?? "", confirmMigrations: defaultMigrationConfirmation(), backgroundMode: false)
                #else
                let (_, result) = chatMigrateInit(dbKey, confirmMigrations: defaultMigrationConfirmation(), backgroundMode: false)
                #endif
                if let e = migrationError(result) { return e }
                try apiSetAppFilePaths(
                    filesFolder: getAppFilesDirectory().path,
                    tempFolder: getTempFilesDirectory().path,
                    assetsFolder: getWallpaperDirectory().deletingLastPathComponent().path
                )
                #if MEASURE_SHARE_MEMORY
                if try apiGetActiveUser() == nil {
                    let user = try apiCreateActiveUser(displayName: "measure")
                    MemoryMeasure.shared.record("user created: \(user.profile.displayName)")
                }
                #endif
                let isRunning = try apiStartChat()
                logger.log(level: .debug, "chat started, running: \(isRunning)")
            }
            try apiSetNetworkConfig(getNetCfg())
            try apiSetEncryptLocalFiles(privacyEncryptLocalFilesGroupDefault.get())
        } catch { return ErrorAlert(error) }
        return nil
    }

    private func migrationError(_ r: DBMigrationResult) -> ErrorAlert? {
        let useKeychain = storeDBPassphraseGroupDefault.get()
        let storedDBKey = kcDatabasePassword.get()
        if case .errorNotADatabase = r {
            Task { await MainActor.run { self.alertRequiresPassword = true } }
        }
        return switch r {
        case .errorNotADatabase:
            if useKeychain && storedDBKey != nil && storedDBKey != "" {
                ErrorAlert(
                    title: "Wrong database passphrase",
                    message: "Database passphrase is different from saved in the keychain."
                )
            } else {
                ErrorAlert(
                    title: "Database encrypted!",
                    message: "Database passphrase is required to open chat."
                )
            }
        case let .errorMigration(_, migrationError):
            switch migrationError {
            case .upgrade:
                ErrorAlert(
                    title: "Database upgrade required",
                    message: "Open the app to upgrade the database."
                )
            case .downgrade:
                ErrorAlert(
                    title: "Database downgrade required",
                    message: "Open the app to downgrade the database."
                )
            case let .migrationError(mtrError):
                ErrorAlert(
                    title: "Incompatible database version",
                    message: mtrErrorDescription(mtrError)
                )
            }
        case let .errorSQL(_, migrationSQLError):
            ErrorAlert(
                title: "Database error",
                message: "Error: \(migrationSQLError)"
            )
        case .errorKeychain:
            ErrorAlert(
                title: "Keychain error",
                message: "Cannot access keychain to save database password"
            )
        case .errorKeyGeneration:
            ErrorAlert(
                title: "Database error",
                message: "Cannot generate random database passphrase"
            )
        case .invalidConfirmation:
            ErrorAlert("Invalid migration confirmation")
        case let .unknown(json):
            ErrorAlert(
                title: "Database error",
                message: "Unknown database error: \(json)"
            )
        case .ok: nil
        }
    }
    
    private func activeUser() -> Result<User, ErrorAlert> {
        do {
            guard let user = try apiGetActiveUser() else {
                return .failure(
                    ErrorAlert(
                        title: "No active profile",
                        message: "Please create a profile in the SimpleX app"
                    )
                )
            }
            return .success(user)
        } catch {
            return .failure(ErrorAlert(error))
        }
    }

    private func fetchChats(_ user: User) -> Result<Array<SEChatData>, ErrorAlert> {
        do {
            return .success(try apiGetChats(userId: user.id))
        } catch {
            return .failure(ErrorAlert(error))
        }
    }

    actor CompletionHandler {
        static var isEventLoopEnabled = false
        private var fileCompleted = false
        private var messageCompleted = false

        func completeFile() { fileCompleted = true }

        func completeMessage() { messageCompleted = true }

        var isRunning: Bool {
            Self.isEventLoopEnabled && !(fileCompleted && messageCompleted)
        }
    }

    /// Polls and processes chat events
    /// Returns when message sending has completed optionally returning and error.
    private func handleEvents(isGroupChat: Bool, isWithoutFile: Bool, chatItemId: ChatItem.ID) async -> ErrorAlert? {
        func isMessage(for item: AChatItem?) -> Bool {
            item.map { $0.chatItem.id == chatItemId } ?? false
        }

        CompletionHandler.isEventLoopEnabled = true
        let ch = CompletionHandler()
        if isWithoutFile { await ch.completeFile() }
        networkTimeout = CFAbsoluteTimeGetCurrent()
        while await ch.isRunning {
            if CFAbsoluteTimeGetCurrent() - networkTimeout > 30 {
                await MainActor.run {
                    self.errorAlert = ErrorAlert(title: "Slow network?", message: "Sending a message takes longer than expected.") {
                        Button("Wait", role: .cancel) { self.networkTimeout = CFAbsoluteTimeGetCurrent() }
                        Button("Cancel", role: .destructive) { self.completion() }
                    }
                }
            }
            let r: APIResult<SEChatEvent>? = recvSimpleXMsg(messageTimeout: 1_000_000)
            switch r {
            case let .result(.sndFileProgressXFTP(_, ci, _, sentSize, totalSize)):
                guard isMessage(for: ci) else { continue }
                networkTimeout = CFAbsoluteTimeGetCurrent()
                await MainActor.run {
                    withAnimation {
                        let progress = Double(sentSize) / Double(totalSize)
                        bottomBar = .loadingBar(progress: progress)
                    }
                }
            case let .result(.sndFileCompleteXFTP(_, ci, _)):
                guard isMessage(for: ci) else { continue }
                if isGroupChat {
                    await MainActor.run { bottomBar = .loadingSpinner }
                }
                await ch.completeFile()
                if await !ch.isRunning { break }
            case let .result(.chatItemsStatusesUpdated(_, chatItems)):
                guard let ci = chatItems.last else { continue }
                guard isMessage(for: ci) else { continue }
                if let (title, message) = ci.chatItem.meta.itemStatus.statusInfo {
                    // `title` and `message` already localized and interpolated
                    return ErrorAlert(
                        title: "\(title)",
                        message: "\(message)"
                    )
                } else if case let .sndSent(sndProgress) = ci.chatItem.meta.itemStatus {
                    switch sndProgress {
                    case .complete:
                        await ch.completeMessage()
                    case .partial:
                        if isGroupChat {
                            Task {
                                try? await Task.sleep(nanoseconds: 5 * NSEC_PER_SEC)
                                await ch.completeMessage()
                            }
                        }
                    }
                }
            case let .result(.sndFileError(_, ci, _, errorMessage)):
                guard isMessage(for: ci) else { continue }
                if let ci { cleanupFile(ci) }
                return ErrorAlert(title: "File error", message: "\(fileErrorInfo(ci) ?? errorMessage)")
            case let .result(.sndFileWarning(_, ci, _, errorMessage)):
                guard isMessage(for: ci) else { continue }
                if let ci { cleanupFile(ci) }
                return ErrorAlert(title: "File error", message: "\(fileErrorInfo(ci) ?? errorMessage)")
            case let .error(chatError):
                return ErrorAlert(chatError)
            default: continue
            }
        }
        return nil
    }
    
    private func fileErrorInfo(_ ci: AChatItem?) -> String? {
        switch ci?.chatItem.file?.fileStatus {
        case let .sndError(e): e.errorInfo
        case let .sndWarning(e): e.errorInfo
        default: nil
        }
    }
}

/// Chat Item Content extracted from `NSItemProvider` without the comment
enum SharedContent {
    case image(preview: String, cryptoFile: CryptoFile)
    case movie(preview: String, duration: Int, cryptoFile: CryptoFile)
    case url(preview: LinkPreview)
    case text(string: String)
    case data(cryptoFile: CryptoFile)

    var cryptoFile: CryptoFile? {
        switch self {
        case let .image(_, cryptoFile): cryptoFile
        case let .movie(_, _, cryptoFile): cryptoFile
        case .url: nil
        case .text: nil
        case let .data(cryptoFile): cryptoFile
        }
    }

    func msgContent(comment: String) -> MsgContent {
        switch self {
        case let .image(preview, _): .image(text: comment, image: preview)
        case let .movie(preview, duration, _): .video(text: comment, image: preview, duration: duration)
        case let .url(preview): .link(text: preview.uri + (comment == "" ? "" : "\n" + comment), preview: preview)
        case .text: .text(comment)
        case .data: .file(comment)
        }
    }

    func prohibited(in chatData: SEChatData, hasSimplexLink: Bool) -> Bool {
        chatData.prohibitedByPref(
            hasSimplexLink: hasSimplexLink,
            isMediaOrFileAttachment: cryptoFile != nil,
            isVoice: false
        )
    }

    #if MEASURE_SHARE_MEMORY
    var measureDescription: String {
        switch self {
        case let .image(preview, cryptoFile): "picture \(cryptoFile.filePath), preview \(preview.count) characters"
        case let .movie(_, duration, cryptoFile): "video \(cryptoFile.filePath), \(duration) s"
        case .url: "link"
        case .text: "text"
        case let .data(cryptoFile): "file \(cryptoFile.filePath)"
        }
    }
    #endif
}

fileprivate enum ShareFailure: Error {
    case alert(ErrorAlert)
    case pictureTooLarge(SharedContent)
}

fileprivate func getSharedContent(_ ip: NSItemProvider, _ senderProfile: LocalProfile) async -> Result<SharedContent, ShareFailure> {
    if let type = firstMatching(of: [.image, .movie, .fileURL, .url, .text]) {
        switch type {
            // Prepare Image message
        case .image:
            switch await sharedImage() {
            case let .picture(preview, cryptoFile)?:
                return .success(.image(preview: preview, cryptoFile: cryptoFile))
            case let .file(cryptoFile)?:
                return .success(.data(cryptoFile: cryptoFile))
            case .tooLarge?:
                return switch await sharedFile() {
                case let .success(file): .failure(.pictureTooLarge(file))
                case let .failure(alert): .failure(.alert(alert))
                }
            case nil: ()
            }
            return .failure(.alert(ErrorAlert("Error preparing message")))

        // Prepare Movie message
        case .movie:
            if let url = try? await inPlaceUrl(type: type),
               let trancodedUrl = await transcodeVideo(from: url),
               let (image, duration) = AVAsset(url: trancodedUrl).generatePreview(),
               let preview = await resizeImageToStrSize(image, maxDataSize: MAX_DATA_SIZE),
               let cryptoFile = moveTempFileFromURL(trancodedUrl) {
                try? FileManager.default.removeItem(at: trancodedUrl)
                return .success(.movie(preview: preview, duration: duration, cryptoFile: cryptoFile))
            } else { return .failure(.alert(ErrorAlert("Error preparing message"))) }

        // Prepare Data message
        case .fileURL:
            return await sharedFile().mapError(ShareFailure.alert)

        // Prepare Link message
        case .url:
            if let url = try? await ip.loadItem(forTypeIdentifier: type.identifier) as? URL {
                let content: SharedContent
                if privacyLinkPreviewsGroupDefault.get() && !privacyLinkPreviewsShowAlertGroupDefault.get(), let linkPreview = await getLinkPreview(for: url) {
                    content = .url(preview: linkPreview)
                } else {
                    content = .text(string: url.absoluteString)
                }
                return .success(content)
            } else { return .failure(.alert(ErrorAlert("Error preparing message"))) }

        // Prepare Text message
        case .text:
            return if let text = try? await ip.loadItem(forTypeIdentifier: type.identifier) as? String {
                .success(.text(string: text))
            } else { .failure(.alert(ErrorAlert("Error preparing message"))) }
        default: return .failure(.alert(ErrorAlert("Unsupported format")))
        }
    } else {
        return .failure(.alert(ErrorAlert("Unsupported format")))
    }

    func sharedFile() async -> Result<SharedContent, ErrorAlert> {
        if let url = try? await inPlaceUrl(type: .data) {
            let size = Int64(fileSize(url) ?? 0)
            let maxSize = getMaxFileSize(.xftp, senderProfile)
            if size > maxSize {
                return .failure(
                    ErrorAlert(
                        title: "Large file!",
                        message: LocalizedStringKey(largeFileMessage(size, badgeIssue: expiredBadgeReason(size, senderProfile)))
                    )
                )
            }
            if let file = saveFileFromURL(url) {
                return .success(.data(cryptoFile: file))
            }
        }
        return .failure(ErrorAlert("Error preparing file"))
    }


    func inPlaceUrl(type: UTType) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let _ = ip.loadInPlaceFileRepresentation(forTypeIdentifier: type.identifier) { url, bool, error in
                if let url = url {
                    cont.resume(returning: url)
                } else if let error = error {
                    cont.resume(throwing: error)
                } else {
                    fatalError("Either `url` or `error` must be present")
                }
            }
        }
    }

    func firstMatching(of types: Array<UTType>) -> UTType? {
        for type in types {
            if ip.hasItemConformingToTypeIdentifier(type.identifier) { return type }
        }
        return nil
    }

    func sharedImage() async -> SharedImage? {
        if let url = try? await inPlaceUrl(type: .image) {
            return saveSharedImage(url, maxSize: MAX_DOWNSAMPLE_SIZE, previewMaxSize: MAX_DATA_SIZE, memoryMB: pictureMemoryMB())
        }
        /// Fallback to loading image data from `ItemProvider`
        /// in case loading from disk is not possible. Required for sharing screenshots.
        guard let data = await imageData() else { return nil }
        let url = getTempFilesDirectory().appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        return (try? data.write(to: url)) != nil ? saveSharedImage(url, maxSize: MAX_DOWNSAMPLE_SIZE, previewMaxSize: MAX_DATA_SIZE, memoryMB: pictureMemoryMB()) : nil
    }

    func imageData() async -> Data? {
        await withCheckedContinuation { cont in
            _ = ip.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                cont.resume(returning: data)
            }
        }
    }
}


fileprivate func transcodeVideo(from input: URL) async -> URL? {
    let outputUrl = URL(
        fileURLWithPath: generateNewFileName(
            getTempFilesDirectory().path + "/" + "video", "mp4",
            fullPath: true
        )
    )
    if await makeVideoQualityLower(input, outputUrl: outputUrl) {
        return outputUrl
    } else {
        try? FileManager.default.removeItem(at: outputUrl)
        return nil
    }
}

#if MEASURE_SHARE_MEMORY
final class MemoryMeasure: @unchecked Sendable {
    static let shared = MemoryMeasure()
    private let lock = NSLock()
    private var peakSinceRecord: UInt64 = 0
    private var lines: [String] = []
    private var show: (String) -> Void = { _ in }

    private init() {
        Thread { [self] in
            while true {
                let footprint = vmInfo().phys_footprint
                lock.lock()
                peakSinceRecord = max(peakSinceRecord, footprint)
                lock.unlock()
                usleep(1000)
            }
        }.start()
    }

    func complete(_ context: NSExtensionContext) {
        record("completing")
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            context.completeRequest(returningItems: nil) { _ in exit(0) }
        }
    }

    func shown(by show: @escaping (String) -> Void) {
        lock.lock()
        self.show = show
        let text = lines.joined(separator: "\n")
        lock.unlock()
        DispatchQueue.main.async { show(text) }
    }

    func record(_ stage: String) {
        let info = vmInfo()
        lock.lock()
        let peak = max(peakSinceRecord, info.phys_footprint)
        peakSinceRecord = info.phys_footprint
        let line = "\(stage) | footprint \(megabytes(info.phys_footprint)) MB, peak since last \(megabytes(peak)) MB, process peak \(megabytes(UInt64(max(0, info.ledger_phys_footprint_peak)))) MB, limit remaining \(megabytes(info.limit_bytes_remaining)) MB"
        lines.append(line)
        let text = lines.joined(separator: "\n")
        let show = self.show
        lock.unlock()
        NSLog("SXMEASURE %@", line)
        DispatchQueue.main.async { show(text) }
    }

    func measureImageFunctions() {
        let api = chatImageAPI
        chatImageAPI = ChatImageAPI(
            open: { [self] request, info in
                record("opening \(sourceKind(request.source)) in \(request.maxWidth)x\(request.maxHeight), budget \(request.memoryMB) MiB")
                let image = api.open(request, info)
                record("opened: status \(info.pointee.status), \(info.pointee.width)x\(info.pointee.height), \(info.pointee.frame_count) frames")
                return image
            },
            nextFrame: { [self] image, pixels, rowBytes, format in
                let duration = api.nextFrame(image, pixels, rowBytes, format)
                record("frame decoded: \(duration)")
                return duration
            },
            close: { [self] image in
                api.close(image)
                record("closed")
            }
        )
        let resize = chatResizeImage
        chatResizeImage = { [self] data, maxSize, png in
            record("encoded for the file: \(data.count) bytes")
            let resized = resize(data, maxSize, png)
            record("resized for the file within \(maxSize) bytes: \(resized.count) characters")
            return resized
        }
        let resizeUri = chatResizeImageUri
        chatResizeImageUri = { [self] data, maxSize in
            record("encoded for the preview: \(data.count) bytes")
            let uri = resizeUri(data, maxSize)
            record("resized for the preview within \(maxSize) bytes: \(uri.count) characters")
            return uri
        }
    }

    func probe(_ text: String, stopped: @escaping () -> Void) {
        let fastUntil = text.split(separator: " ").last.flatMap { UInt64($0) }.map { $0 << 20 } ?? UInt64.max
        record("probe started: \(text)")
        Thread { [self] in
            var blocks: [UnsafeMutableRawPointer] = []
            while blocks.count < 2048 {
                let block = UnsafeMutableRawPointer.allocate(byteCount: 1 << 20, alignment: 16)
                arc4random_buf(block, 1 << 20)
                blocks.append(block)
                let info = vmInfo()
                let line = "probe \(blocks.count) MiB | footprint \(megabytes(info.phys_footprint)) MB, limit remaining \(megabytes(info.limit_bytes_remaining)) MB"
                NSLog("SXMEASURE %@", line)
                lock.lock()
                let text = (lines + [line]).joined(separator: "\n")
                let show = self.show
                lock.unlock()
                DispatchQueue.main.async { show(text) }
                usleep(info.phys_footprint < fastUntil ? 20_000 : 250_000)
            }
            record("probe stopped at \(blocks.count) MiB without termination")
            DispatchQueue.main.async(execute: stopped)
        }.start()
    }

    func device() -> String {
        var name = utsname()
        uname(&name)
        let machine = withUnsafeBytes(of: &name.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return "\(machine), iOS \(UIDevice.current.systemVersion), physical memory \(megabytes(ProcessInfo.processInfo.physicalMemory)) MB"
    }
}

private func sourceKind(_ source: ImageSource) -> String {
    switch source {
    case .file: "chat file"
    case .linkPreview: "link preview"
    case let .pickedFile(url): "shared file \(url.lastPathComponent)"
    case .dataURI: "data URI"
    }
}

private func vmInfo() -> task_vm_info_data_t {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return info
}

private func megabytes(_ bytes: UInt64) -> String {
    String(format: "%.1f", Double(bytes) / 1_048_576)
}
#endif

