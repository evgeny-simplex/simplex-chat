import XCTest
import SwiftUI
import UserNotifications
@testable import SimpleX
@testable import SimpleXChat

final class ChatListRulesTests: RecordedAPITestCase {
    private let ntfManager = NtfManager.shared
    private let chatTime = Date(timeIntervalSince1970: 981_194_400)
    private let itemTime = Date(timeIntervalSince1970: 1_017_996_000)
    private var receivedItems = false

    @MainActor
    override func setUp() async throws {
        try await super.setUp()
        NtfManager.shared = RecordingNtfManager { _ in }
        try recorded("chat-list/chats")
        let users = try await listUsersAsync()
        ChatModel.shared.users = users
        ChatModel.shared.currentUser = try XCTUnwrap(users.first { $0.user.activeUser }).user
        ChatModel.shared.updateChats(try await apiGetChatsAsync())
        ChatTagsModel.shared.userTags = try await apiGetChatTagsAsync()
        ChatTagsModel.shared.updateChatTags(ChatModel.shared.chats)
    }

    @MainActor
    override func tearDown() async throws {
        if receivedItems {
            try await Task.sleep(nanoseconds: 1_100_000_000)
        }
        ChatModel.shared.popChatCollector.clear()
        ChatModel.shared.im.reversedChatItems = []
        ChatModel.shared.chatToTop = nil
        ChatModel.shared.users = []
        ChatTagsModel.shared.userTags = []
        ChatTagsModel.shared.activeFilter = nil
        ChatTagsModel.shared.presetTags = [:]
        ChatTagsModel.shared.unreadTags = [:]
        ChatTagsModel.shared.priorityTags = [:]
        NtfManager.shared = ntfManager
        UNUserNotificationCenter.current().delegate = ntfManager
        try await super.tearDown()
    }

    @MainActor
    func testNewItemMovesItsChatToTheTop() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        await receive(events[0])
        try await assertOrder(moved(initial, "club"))
    }

    @MainActor
    func testMovesWithinTwoSecondsAreGatheredIntoOneReorderLatestFirst() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        await receive(events[0])
        let afterLunch = moved(initial, "club")
        try await assertOrder(afterLunch)
        let start = ProcessInfo.processInfo.systemUptime
        await receive(events[1])
        await receive(events[2])
        try await assertOrder(moved(afterLunch, "ops", "cath"))
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 1.8)
    }

    @MainActor
    func testItemUpdatedAsNewMovesItsChatToTheTop() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        await receive(events[3])
        try await assertOrder(moved(initial, "team"))
        XCTAssertEqual(try chat("team").chatItems.last?.text, "morning again")
    }

    @MainActor
    func testSentItemMovesItsChatWithTheGatheredMoves() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        await receive(events[0])
        let afterLunch = moved(initial, "club")
        try await assertOrder(afterLunch)
        let start = ProcessInfo.processInfo.systemUptime
        let (cInfo, sent) = try sentItem()
        ChatModel.shared.addChatItem(cInfo, sent)
        try await assertOrder(moved(afterLunch, "cath"))
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 1.8)
    }

    @MainActor
    func testOpenChatKeepsItsPlaceAndMovesToTheTopWhenLeft() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        let cath = try id("cath")
        ChatModel.shared.chatId = cath
        await receive(events[1])
        await receive(events[0])
        try await assertOrder(moved(initial, "club"))
        XCTAssertEqual(ChatModel.shared.chatToTop, cath)
        ChatListView.popChatToTop(ChatModel.shared, currentChatId: cath)
        XCTAssertEqual(labels(), moved(initial, "club"))
        XCTAssertEqual(ChatModel.shared.chatToTop, cath)
        ChatModel.shared.chatId = nil
        ChatListView.popChatToTop(ChatModel.shared, currentChatId: nil)
        XCTAssertEqual(labels(), moved(initial, "cath", "club"))
        XCTAssertNil(ChatModel.shared.chatToTop)
    }

    @MainActor
    func testChatAbsentFromTheListIsInsertedAtTheTop() async throws {
        let events = try recordedEvents("chat-list/events")
        let initial = labels()
        ChatModel.shared.removeChat(try id("club"))
        await receive(events[0])
        XCTAssertEqual(labels(), moved(initial, "club"))
    }

    @MainActor
    func testProfileSwitchInAChatReloadsTheListWithThatChatFirst() async throws {
        let initial = labels()
        let cath = try id("cath")
        ChatModel.shared.chatId = cath
        ChatModel.shared.updateChats(try await apiGetChatsAsync(), keepingChatId: cath)
        XCTAssertEqual(labels(), moved(initial, "cath"))
    }

    @MainActor
    func testListLeavesOutDeletedChatsAndContactCards() {
        XCTAssertTrue(Set(labels()).isSuperset(of: ["dan", "frank"]))
        XCTAssertEqual(shown(), labels().filter { !["dan", "frank"].contains($0) })
    }

    @MainActor
    func testPresetFiltersShowTheirKindsOfChats() {
        XCTAssertEqual(shown(filter: .presetTag(.groupReports)), inListOrder())
        XCTAssertEqual(shown(filter: .presetTag(.favorites)), inListOrder("bob"))
        XCTAssertEqual(shown(filter: .presetTag(.contacts)), inListOrder("bob", "cath", "eve", "pending"))
        XCTAssertEqual(shown(filter: .presetTag(.groups)), inListOrder("team", "club", "ops"))
        XCTAssertEqual(shown(filter: .presetTag(.channels)), inListOrder("news"))
        XCTAssertEqual(shown(filter: .presetTag(.business)), inListOrder("biz"))
        XCTAssertEqual(shown(filter: .presetTag(.notes)), inListOrder("notes"))
    }

    @MainActor
    func testUserListFilterShowsTheChatsOfTheList() throws {
        XCTAssertEqual(shown(filter: .userTag(try tag("work"))), inListOrder("bob", "team", "ops"))
        XCTAssertEqual(shown(filter: .userTag(try tag("friends"))), inListOrder("club"))
    }

    @MainActor
    func testUnreadFilterFollowsTheNotificationModeOfEachChat() throws {
        let tags: [String: UnreadTag] = [
            "bob": .unread,
            "team": .unread,
            "cath": .read,
            "club": .read,
            "ops": .highPriority,
            "dan": .unread,
            "notes": .unread,
            "frank": .read,
            "eve": .read,
            "news": .read,
            "biz": .read,
            "pending": .read
        ]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: try labels().map { ($0, try chat($0).unreadTag) }), tags)
        XCTAssertEqual(shown(filter: .unread), inListOrder("bob", "team", "ops", "notes"))
    }

    @MainActor
    func testOpenChatIsNotKeptInFiltersAndSearch() throws {
        ChatModel.shared.chatId = try id("cath")
        XCTAssertEqual(shown(filter: .presetTag(.favorites)), inListOrder("bob"))
        XCTAssertEqual(shown(filter: .userTag(try tag("work"))), inListOrder("bob", "team", "ops"))
        XCTAssertEqual(shown(search: "no such name"), inListOrder())
        ChatModel.shared.chatId = try id("dan")
        XCTAssertEqual(shown(), labels().filter { !["dan", "frank"].contains($0) })
    }

    @MainActor
    func testChatsFoundByLinkAreShownAlone() throws {
        let found: Set<String> = try [id("bob"), id("team")]
        XCTAssertEqual(shown(linkChats: found), inListOrder("bob", "team"))
        XCTAssertEqual(shown(search: "club", linkChats: found), inListOrder("bob", "team"))
        XCTAssertEqual(shown(filter: .presetTag(.notes), linkChats: found), inListOrder("bob", "team"))
    }

    @MainActor
    func testSearchMatchesTheShownDisplayAndFullNameOfAContact() {
        XCTAssertEqual(shown(search: "kitty"), inListOrder("cath"))
        XCTAssertEqual(shown(search: "cath"), inListOrder("cath"))
        XCTAssertEqual(shown(search: "smith"), inListOrder("cath"))
    }

    @MainActor
    func testSearchMatchesAnAliasedGroupByItsAliasOnly() {
        XCTAssertEqual(shown(search: "night"), inListOrder("ops"))
        XCTAssertEqual(shown(search: "operations"), inListOrder())
        XCTAssertEqual(shown(search: "ops"), inListOrder())
        XCTAssertEqual(shown(search: "team"), inListOrder("team"))
    }

    @MainActor
    func testSearchFindsChannelsBusinessesNotesPendingConnectionsAndContactsWithRequests() {
        XCTAssertEqual(shown(search: "news"), inListOrder("news"))
        XCTAssertEqual(shown(search: "biz"), inListOrder("biz"))
        XCTAssertEqual(shown(search: "private notes"), inListOrder("notes"))
        XCTAssertEqual(shown(search: "eve"), inListOrder("eve"))
        XCTAssertEqual(shown(search: "grace"), inListOrder("pending"))
    }

    @MainActor
    func testSearchLeavesOutDeletedChatsAndContactCards() {
        XCTAssertEqual(shown(search: "dan"), inListOrder())
        XCTAssertEqual(shown(search: "frank"), inListOrder())
    }

    @MainActor
    func testSearchIgnoresTheFilter() {
        XCTAssertEqual(shown(search: "kitty", filter: .presetTag(.favorites)), inListOrder("cath"))
    }

    @MainActor
    func testSearchTextIsTrimmedLowercasedAndClearedByAShownLink() {
        XCTAssertEqual(ChatListView.searchString("  GRACE ", showingLink: false), "grace")
        XCTAssertEqual(ChatListView.searchString("kitty", showingLink: true), "")
    }

    @MainActor
    func testPresetCountsCountTheChatsOfEachKind() {
        let counts = PresetTag.allCases.map { ChatTagsModel.shared.presetTags[$0] ?? 0 }
        XCTAssertEqual(counts, [0, 1, 4, 3, 1, 1, 1])
    }

    @MainActor
    func testListCountsCountUnreadAndImportantChatsOneSecondAfterAnItem() async throws {
        let events = try recordedEvents("chat-list/events")
        XCTAssertEqual(listCounts(), ["work": [3, 1], "friends": [0, 0]])
        let start = ProcessInfo.processInfo.systemUptime
        await receive(events[0])
        try? await waitFor { self.listCounts() == ["work": [3, 1], "friends": [1, 0]] }
        XCTAssertEqual(listCounts(), ["work": [3, 1], "friends": [1, 0]])
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 0.95)
    }

    @MainActor
    func testRemovedFavoriteClearsTheFavoritesFilter() {
        let tm = ChatTagsModel.shared
        tm.activeFilter = .presetTag(.favorites)
        tm.updateChatFavorite(favorite: false, wasFavorite: true)
        XCTAssertEqual(tm.presetTags[.favorites], 0)
        XCTAssertNil(tm.activeFilter)
    }

    @MainActor
    func testHiddenProfileIsLeftOutOfTheUserPicker() throws {
        let users = ChatModel.shared.users
        let active = try XCTUnwrap(users.first { $0.user.activeUser })
        var hidden = try XCTUnwrap(users.first { !$0.user.activeUser })
        XCTAssertTrue(hidden.user.hidden)
        XCTAssertEqual(UserPicker.otherUsers(users, currentUserId: active.user.userId).map(\.user.userId), [])
        hidden.user.viewPwdHash = nil
        XCTAssertEqual(UserPicker.otherUsers([active, hidden], currentUserId: active.user.userId).map(\.user.userId), [hidden.user.userId])
    }

    @MainActor
    func testHiddenProfileIsLeftOutOfTheProfileButtonDot() throws {
        let users = ChatModel.shared.users
        let active = try XCTUnwrap(users.first { $0.user.activeUser })
        var hidden = try XCTUnwrap(users.first { !$0.user.activeUser })
        XCTAssertTrue(hidden.user.hidden)
        XCTAssertGreaterThan(hidden.unreadCount, 0)
        XCTAssertTrue(ChatListView.allRead(users))
        hidden.user.viewPwdHash = nil
        XCTAssertFalse(ChatListView.allRead([active, hidden]))
    }

    @MainActor
    func testAppIconBadgeCountsOnlyProfilesThatShowNotifications() async throws {
        try recorded("chat-list/profiles")
        let users = try await listUsersAsync()
        let active = users.filter { $0.user.activeUser }
        let others = users.filter { !$0.user.activeUser }
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: others.map { (privacy($0.user), $0.unreadCount) }), ["hidden": 1, "muted": 1, "shown": 1])
        ChatModel.shared.users = active
        let activeProfileCount = ChatModel.shared.totalUnreadCountForAllUsers()
        var added: [String: Int] = [:]
        for u in others {
            ChatModel.shared.users = active + [u]
            added[privacy(u.user)] = ChatModel.shared.totalUnreadCountForAllUsers() - activeProfileCount
        }
        XCTAssertEqual(added, ["hidden": 0, "muted": 0, "shown": 1])
    }

    @MainActor
    func testNewMessageChangesTheAppIconBadgeOnlyInProfilesThatShowNotifications() async throws {
        try recorded("chat-list/profiles")
        let users = try await listUsersAsync()
        ChatModel.shared.users = users
        let iconBadge = IconBadgeNtfManager()
        NtfManager.shared = iconBadge
        var badgeChanges: [String: Int] = [:]
        for event in try recordedEvents("chat-list/profile-events") {
            guard case let .newChatItems(ref, _) = event, let user = ChatModel.shared.getUser(ref.userId) else { return XCTFail("not a new item of a profile: \(event.responseType)") }
            let before = iconBadge.count
            await receive(event)
            badgeChanges[privacy(user)] = iconBadge.count - before
        }
        XCTAssertEqual(badgeChanges, ["hidden": 0, "muted": 0, "shown": 1])
        XCTAssertEqual(ChatModel.shared.users.map(\.unreadCount), users.map { $0.user.activeUser ? $0.unreadCount : $0.unreadCount + 1 })
    }

    @MainActor
    func testReadChatOfMutedActiveProfileChangesTheAppIconBadgeBeforeTheChatStarts() async throws {
        try recorded("chat-list/muted-active")
        let user = try XCTUnwrap(try apiGetActiveUser())
        XCTAssertEqual(privacy(user), "muted")
        ChatModel.shared.currentUser = user
        ChatModel.shared.users = []
        ChatModel.shared.updateChats(try await apiGetChatsAsync())
        XCTAssertEqual(ChatModel.shared.totalUnreadCountForAllUsers(), 1)
        let iconBadge = IconBadgeNtfManager()
        NtfManager.shared = iconBadge
        ChatModel.shared.markAllChatItemsRead(ChatModel.shared.im, try chat("eve").chatInfo)
        XCTAssertEqual(iconBadge.count, -1)
    }

    @MainActor
    func testPrivacyChangeOfAProfileSetsTheAppIconBadge() async throws {
        try recorded("chat-list/privacy")
        ChatModel.shared.users = try await listUsersAsync()
        let shown = try XCTUnwrap(ChatModel.shared.users.first { !$0.user.activeUser && $0.user.showNtfs })
        XCTAssertGreaterThan(shown.unreadCount, 0)
        let counted = ChatModel.shared.totalUnreadCountForAllUsers()
        let iconBadge = IconBadgeNtfManager()
        NtfManager.shared = iconBadge
        let userId = shown.user.userId
        let changes: [() async throws -> User] = [
            { try await apiMuteUser(userId) },
            { try await apiUnmuteUser(userId) },
            { try await apiHideUser(userId, viewPwd: "password") },
            { try await apiUnhideUser(userId, viewPwd: "password") }
        ]
        var badges: [Int] = []
        for change in changes {
            ChatModel.shared.updateUserPrivacy(try await change())
            badges.append(iconBadge.count)
        }
        let leftOut = counted - shown.unreadCount
        XCTAssertEqual(badges, [leftOut, counted, leftOut, counted])
    }

    @MainActor
    func testDeletingAProfileSetsTheAppIconBadge() async throws {
        try recorded("chat-list/privacy")
        ChatModel.shared.users = try await listUsersAsync()
        let shown = try XCTUnwrap(ChatModel.shared.users.first { !$0.user.activeUser && $0.user.showNtfs })
        XCTAssertGreaterThan(shown.unreadCount, 0)
        let counted = ChatModel.shared.totalUnreadCountForAllUsers()
        let iconBadge = IconBadgeNtfManager()
        NtfManager.shared = iconBadge
        try await apiDeleteUser(shown.user.userId, false, viewPwd: nil)
        ChatModel.shared.removeUser(shown.user)
        XCTAssertEqual(iconBadge.count, counted - shown.unreadCount)
    }

    @MainActor
    func testRowShowsTheTimeOfItsLastItem() throws {
        let bob = try chat("bob")
        var item = try XCTUnwrap(bob.chatItems.last)
        item.meta.itemTs = itemTime
        let row = Chat(chatInfo: try XCTUnwrap(withChatTime(bob.chatInfo)), chatItems: [item], chatStats: bob.chatStats)
        XCTAssertEqual(ChatPreviewView(chat: row, progressByTimeout: .constant(false)).chatTs, itemTime)
    }

    @MainActor
    func testRowWithoutItemsOrWithTheChatBannerShowsTheChatTime() throws {
        let frank = try chat("frank")
        XCTAssertEqual(frank.chatItems.count, 0)
        let noItems = Chat(chatInfo: try XCTUnwrap(withChatTime(frank.chatInfo)), chatItems: [])
        XCTAssertEqual(ChatPreviewView(chat: noItems, progressByTimeout: .constant(false)).chatTs, chatTime)
        let bob = try chat("bob")
        var banner = try XCTUnwrap(bob.chatItems.last)
        banner.content = .chatBanner
        banner.meta.itemTs = itemTime
        let bannerRow = Chat(chatInfo: try XCTUnwrap(withChatTime(bob.chatInfo)), chatItems: [banner])
        XCTAssertEqual(ChatPreviewView(chat: bannerRow, progressByTimeout: .constant(false)).chatTs, chatTime)
    }

    @MainActor
    private func labels(_ chats: [Chat]? = nil) -> [String] {
        (chats ?? ChatModel.shared.chats).map { chat in
            switch chat.chatInfo {
            case .local: "notes"
            case .contactConnection: "pending"
            default: chat.chatInfo.localDisplayName
            }
        }
    }

    @MainActor
    private func chat(_ name: String) throws -> Chat {
        let chats = ChatModel.shared.chats
        return try XCTUnwrap(chats.first { labels([$0]) == [name] }, "no chat \(name) in \(labels())")
    }

    @MainActor
    private func id(_ name: String) throws -> String {
        try chat(name).id
    }

    @MainActor
    private func tag(_ text: String) throws -> ChatTag {
        try XCTUnwrap(ChatTagsModel.shared.userTags.first { $0.chatTagText == text })
    }

    private func moved(_ order: [String], _ names: String...) -> [String] {
        names + order.filter { !names.contains($0) }
    }

    @MainActor
    private func inListOrder(_ names: String...) -> [String] {
        labels().filter { names.contains($0) }
    }

    @MainActor
    private func shown(search: String = "", filter: ActiveFilter? = nil, linkChats: Set<String> = []) -> [String] {
        labels(ChatListView.filteredChats(ChatModel.shared.chats, linkChats: linkChats, search: search, filter: filter))
    }

    @MainActor
    private func listCounts() -> [String: [Int]] {
        let tm = ChatTagsModel.shared
        return Dictionary(uniqueKeysWithValues: tm.userTags.map { ($0.chatTagText, [tm.unreadTags[$0.chatTagId] ?? 0, tm.priorityTags[$0.chatTagId] ?? 0]) })
    }

    private func privacy(_ user: User) -> String {
        user.hidden ? "hidden" : user.showNtfs ? "shown" : "muted"
    }

    @MainActor
    private func assertOrder(_ expected: [String], file: StaticString = #filePath, line: UInt = #line) async throws {
        try? await waitFor { self.labels() == expected }
        XCTAssertEqual(labels(), expected, file: file, line: line)
    }

    @MainActor
    private func receive(_ event: ChatEvent) async {
        receivedItems = true
        await processReceivedMsg(event)
    }

    private func sentItem() throws -> (ChatInfo, ChatItem) {
        let commands = try XCTUnwrap((try fixtureJSON("chat-list/sent") as? [String: [String: Any]])?["commands"])
        let response = try XCTUnwrap(commands.values.first)
        let decoded: APIResult<ChatResponse1> = decodeAPIResult(try JSONSerialization.data(withJSONObject: singleFieldJSON(response)))
        let items: [AChatItem]? = if case let .result(.newChatItems(_, items)) = decoded { items } else { nil }
        let item = try XCTUnwrap(items?.first, "not new items: \(decoded.responseType)")
        return (item.chatInfo, item.chatItem)
    }

    private func withChatTime(_ chatInfo: ChatInfo) -> ChatInfo? {
        guard case var .direct(contact) = chatInfo else { return nil }
        contact.chatTs = chatTime
        return .direct(contact: contact)
    }
}

private final class IconBadgeNtfManager: NtfManager {
    var count = 0

    override func setNtfBadgeCount(_ count: Int) {
        self.count = count
    }

    override func changeNtfBadgeCount(by change: Int) {
        count += change
    }
}
