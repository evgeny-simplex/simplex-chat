import XCTest
import SwiftUI
import UIKit
import UserNotifications
@testable import SimpleX
@testable import SimpleXChat

final class VideoMediaTests: RecordedAPITestCase {
    private let ntfManager = NtfManager.shared
    private let sentLock = NSLock()
    private var sent: [String] = []
    private var notified: [String] = []
    private var windows: [UIWindow] = []
    private let preview = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }

    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        mediaReads = []
    }

    @MainActor
    override func tearDown() async throws {
        for window in windows {
            window.isHidden = true
            window.rootViewController = nil
        }
        windows = []
        mediaReader.sync {}
        try await Task.sleep(nanoseconds: 100_000_000)
        mediaReads = []
        ChatModel.shared.im.reversedChatItems = []
        NtfManager.shared = ntfManager
        UNUserNotificationCenter.current().delegate = ntfManager
        VideoPlayerView.players = [:]
        try? FileManager.default.removeItem(at: getAppFilePath("h264.mp4"))
        try await super.tearDown()
    }

    @MainActor
    func testRecordedReadsHaveTheShapeOfEachVideo() throws {
        try recorded("files/read-media")
        XCTAssertEqual(try readItem(1)?.file?.fileMedia, .video(videoWidth: 320, videoHeight: 240, duration: 2))
        XCTAssertEqual(try readItem(2)?.file?.fileMedia, .video(videoWidth: 240, videoHeight: 320, duration: 2))
        XCTAssertEqual(try readItem(6)?.file?.fileMedia, .file)
        XCTAssertEqual(try readItem(2)?.file?.mediaSize, CGSize(width: 240, height: 320))
        XCTAssertNil(try readItem(6)?.file?.mediaSize)
    }

    @MainActor
    func testReadMediaPutsTheShapeAndLengthInTheListedItem() async throws {
        try recorded("files/received-video")
        let chat = try XCTUnwrap(receivedChat())
        XCTAssertNil(chat.chatItems.last?.file?.fileMedia)
        ChatModel.shared.addChat(Chat(chat))
        try recorded("files/read-media")
        await readMedia(fileId: 1)
        XCTAssertEqual(ChatModel.shared.getChat("@2")?.chatItems.last?.file?.fileMedia, .video(videoWidth: 320, videoHeight: 240, duration: 2))
    }

    @MainActor
    func testReadOfAnItemNotLoadedInTheOpenChatAddsNothing() async throws {
        try recorded("files/received-video")
        let chat = try XCTUnwrap(receivedChat())
        var later = try XCTUnwrap(chat.chatItems.last)
        later.meta.itemId += 100
        openChat(chat, later)
        try recorded("files/read-media")
        await readMedia(fileId: 1)
        XCTAssertEqual(ChatModel.shared.im.reversedChatItems.map(\.id), [later.id])
        XCTAssertEqual(ChatModel.shared.getChat("@2")?.chatItems.map(\.id), [later.id])
        XCTAssertEqual(notified, [])
    }

    @MainActor
    func testReadChangesOnlyTheMediaOfTheLoadedItem() async throws {
        try recorded("files/received-video")
        let chat = try XCTUnwrap(receivedChat())
        var edited = try XCTUnwrap(chat.chatItems.last)
        edited.meta.itemEdited = true
        openChat(chat, edited)
        try recorded("files/read-media")
        await readMedia(fileId: 1)
        for shown in [ChatModel.shared.im.reversedChatItems.first, ChatModel.shared.getChat("@2")?.chatItems.last] {
            let item = try XCTUnwrap(shown)
            XCTAssertEqual(item.id, edited.id)
            XCTAssertTrue(item.meta.itemEdited)
            XCTAssertEqual(item.file?.fileMedia, .video(videoWidth: 320, videoHeight: 240, duration: 2))
        }
        XCTAssertEqual(notified, [])
    }

    @MainActor
    func testMediaOfAFileIsReadOnceInARun() async throws {
        sendSimpleXCmdStr = { [unowned self] cmd, _, _ in
            self.sentLock.lock()
            self.sent.append(cmd)
            self.sentLock.unlock()
            return nil
        }
        await readMedia(fileId: 1)
        await readMedia(fileId: 1)
        await readMedia(fileId: 2)
        await readMedia(fileId: 2)
        XCTAssertEqual(sentCommands(), ["/_read media 1", "/_read media 2"])
    }

    @MainActor
    func testMediaIsReadOneFileAtATime() async throws {
        try recordedSent("files/read-media")
        let recordedCmd = sendSimpleXCmdStr
        let release = DispatchSemaphore(value: 0)
        sendSimpleXCmdStr = { cmd, ctrl, retryNum in
            let r = recordedCmd(cmd, ctrl, retryNum)
            if cmd == "/_read media 1" { _ = release.wait(timeout: .now() + 5) }
            return r
        }
        let first = Task.detached { await readMedia(fileId: 1) }
        try await waitFor { self.sentCommands() == ["/_read media 1"] }
        let second = Task.detached { await readMedia(fileId: 2) }
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(sentCommands(), ["/_read media 1"])
        release.signal()
        await first.value
        await second.value
        XCTAssertEqual(sentCommands(), ["/_read media 1", "/_read media 2"])
    }

    @MainActor
    func testVideoIsSizedByTheShapeThatTheCoreRead() throws {
        try recorded("files/received-video")
        let received = try XCTUnwrap(receivedChat()?.chatItems.last)
        try recorded("files/read-media")
        XCTAssertEqual(ratio(received), 1, accuracy: 0.01)
        XCTAssertEqual(try ratio(XCTUnwrap(readItem(1))), 0.75, accuracy: 0.01)
        XCTAssertEqual(try ratio(XCTUnwrap(readItem(2))), 4.0 / 3.0, accuracy: 0.01)
        XCTAssertEqual(try ratio(XCTUnwrap(readItem(6))), 1, accuracy: 0.01)
    }

    @MainActor
    func testVideoReadAsAFileShowsAsAFileItem() async throws {
        try recorded("files/read-media")
        for terminal in [false, true] {
            try await assertShownAsAFile { item in
                ChatItemView(chat: Chat.sampleData, im: ItemsModel(secondaryIMFilter: nil), chatItem: item, scrollToItem: { _ in }, maxWidth: 300)
                    .modifier(ChatItemClipped(item, tailVisible: true))
                    .environment(\.terminalLayout, terminal)
            }
        }
    }

    @MainActor
    func testVideoReadAsAFileShowsAsAFileInTheChatList() async throws {
        try recorded("files/read-media")
        try await assertShownAsAFile { item in
            ChatPreviewView(chat: Chat(chatInfo: Chat.sampleData.chatInfo, chatItems: [item]), progressByTimeout: .constant(false))
        }
    }

    @MainActor
    func testDownloadedVideoWithoutMediaIsReadWhenShown() async throws {
        try recorded("files/received-video")
        let chat = try XCTUnwrap(receivedChat())
        let item = try XCTUnwrap(chat.chatItems.last)
        ChatModel.shared.addChat(Chat(chat))
        try recordedSent("files/read-media")
        try show(item)
        try await waitFor { self.sentCommands().contains("/_read media 1") }
        try await waitFor { ChatModel.shared.getChat("@2")?.chatItems.last?.file?.fileMedia != nil }
        XCTAssertEqual(sentCommands(), ["/_read media 1"])
    }

    @MainActor
    func testSentVideoWithoutMediaIsReadWhenShown() async throws {
        try recorded("files/received-video")
        var item = try XCTUnwrap(receivedChat()?.chatItems.last)
        item.chatDir = .directSnd
        item.file?.fileStatus = .sndComplete
        try recordedSent("files/read-media")
        try show(item)
        try await waitFor { self.sentCommands().contains("/_read media 1") }
        XCTAssertEqual(sentCommands(), ["/_read media 1"])
    }

    @MainActor
    func testVideoWithMediaOrNotDownloadedIsNotRead() async throws {
        try recorded("files/received-video")
        let item = try XCTUnwrap(receivedChat()?.chatItems.last)
        try recordedSent("files/read-media")
        var notDownloaded = item
        notDownloaded.file?.fileStatus = .rcvInvitation
        try show(XCTUnwrap(readItem(1)))
        try show(XCTUnwrap(readItem(6)))
        try show(notDownloaded)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(sentCommands(), [])
    }

    @MainActor
    func testDownloadedVideoShowsTheSenderPictureWithoutAPlayerUntilPlayed() async throws {
        try recorded("files/received-video")
        let item = try XCTUnwrap(receivedChat()?.chatItems.last)
        XCTAssertNil(item.file?.fileSource?.cryptoArgs)
        let path = try XCTUnwrap(item.file?.fileSource?.filePath)
        try FileManager.default.createDirectory(at: getAppFilesDirectory(), withIntermediateDirectories: true)
        try Data(repeating: 0, count: 64).write(to: getAppFilePath(path))
        try recordedSent("files/read-media")
        VideoPlayerView.players = [:]
        try show(XCTUnwrap(readItem(1)))
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(VideoPlayerView.players.count, 0)
        XCTAssertEqual(sentCommands(), [])
    }

    private func readItem(_ fileId: Int64) throws -> ChatItem? {
        let r: ChatResponse2 = try recordedResult("/_read media \(fileId)")
        if case let .mediaRead(_, aChatItem) = r { return aChatItem.chatItem }
        return nil
    }

    @MainActor
    private func openChat(_ chat: ChatData, _ loaded: ChatItem) {
        NtfManager.shared = RecordingNtfManager { [unowned self] in self.notified.append($0) }
        ChatModel.shared.addChat(Chat(chatInfo: chat.chatInfo, chatItems: [loaded]))
        ChatModel.shared.chatId = chat.chatInfo.id
        ChatModel.shared.im.reversedChatItems = [loaded]
    }

    private func receivedChat() throws -> ChatData? {
        let r: ChatResponse0 = try recordedResult("/_get chat @2 count=1")
        if case let .apiChat(_, chat, _) = r { return chat }
        return nil
    }

    @MainActor
    private func videoView(_ item: ChatItem) -> some View {
        CIVideoView(chatItem: item, preview: preview, duration: 9, maxWidth: 300, videoWidth: nil, showFullscreenPlayer: .constant(false))
            .environmentObject(ChatModel.shared)
            .environmentObject(AppTheme.shared)
    }

    @MainActor
    private func ratio(_ item: ChatItem) -> CGFloat {
        let size = UIHostingController(rootView: videoView(item)).sizeThatFits(in: CGSize(width: 300, height: 2000))
        return size.height / size.width
    }

    @MainActor
    private func assertShownAsAFile<V: View>(file: StaticString = #filePath, line: UInt = #line, _ view: (ChatItem) -> V) async throws {
        let asFile = try XCTUnwrap(readItem(6))
        let shown = try show(view(asFile))
        let fileShown = try show(view(fileMessage(asFile)))
        try? await waitFor { self.pixels(shown) == self.pixels(fileShown) }
        XCTAssertEqual(pixels(shown), pixels(fileShown), file: file, line: line)
        let played = try XCTUnwrap(readItem(1))
        let playedShown = try show(view(played))
        let playedFileShown = try show(view(fileMessage(played)))
        XCTAssertNotEqual(pixels(playedShown), pixels(playedFileShown), file: file, line: line)
    }

    private func fileMessage(_ item: ChatItem) -> ChatItem {
        var file = item
        file.content = .rcvMsgContent(msgContent: .file(item.content.text))
        return file
    }

    @MainActor
    private func pixels(_ window: UIWindow) -> Data? {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }.pngData()
    }

    @MainActor
    private func show(_ item: ChatItem) throws {
        try show(videoView(item))
    }

    @MainActor
    @discardableResult
    private func show(_ view: some View) throws -> UIWindow {
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: windowScene)
        window.rootViewController = UIHostingController(rootView: view
            .environmentObject(ChatModel.shared)
            .environmentObject(ChatTagsModel.shared)
            .environmentObject(AppTheme.shared))
        window.frame = windowScene.screen.bounds
        window.isHidden = false
        windows.append(window)
        return window
    }

    private func recordedSent(_ fixture: String) throws {
        try recorded(fixture)
        let recordedCmd = sendSimpleXCmdStr
        sendSimpleXCmdStr = { [unowned self] cmd, ctrl, retryNum in
            self.sentLock.lock()
            self.sent.append(cmd)
            self.sentLock.unlock()
            return recordedCmd(cmd, ctrl, retryNum)
        }
    }

    private func sentCommands() -> [String] {
        sentLock.lock()
        defer { sentLock.unlock() }
        return sent
    }
}
