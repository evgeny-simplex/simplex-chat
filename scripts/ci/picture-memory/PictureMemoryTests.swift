
final class PictureMemoryTests: XCTestCase {
    @MainActor
    func testLoadedPictures() throws {
        try scrollPictures(loaded: true)
    }

    @MainActor
    func testPreviews() throws {
        try scrollPictures(loaded: false)
    }

    @MainActor
    private func scrollPictures(loaded: Bool) throws {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: env["MEMORY_OUT"] ?? NSTemporaryDirectory() + "memory.json")
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let deadline = Date.now.addingTimeInterval(60)
        while !hasChatCtrl() && Date.now < deadline {
            RunLoop.main.run(until: Date.now.addingTimeInterval(0.2))
        }
        try XCTSkipUnless(hasChatCtrl(), "chat controller not initialized")
        settle()
        let theme = snapshotTheme(false)
        CurrentColors = theme
        let appTheme = theme.toAppTheme()
        var fileBytes = 0
        let items = try (0..<60).map { (i: Int) -> ChatItem in
            let landscape = i % 2 == 0
            let name = "picture-memory-\(i).jpg"
            let (data, preview) = autoreleasepool {
                (
                    memoryPhoto(i, landscape ? CGSize(width: 1744, height: 1308) : CGSize(width: 1308, height: 1744), quality: 0.75),
                    memoryPhoto(i, landscape ? CGSize(width: 560, height: 420) : CGSize(width: 420, height: 560), quality: 0.2)
                )
            }
            fileBytes += data.count
            let args = try writeCryptoFile(path: getAppFilePath(name).path, data: data)
            let id = Int64(i + 1)
            var file = CIFile.getSample(fileId: id, fileName: name, fileSize: Int64(data.count), filePath: name, fileStatus: loaded ? .rcvComplete : .rcvInvitation)
            file.fileSource = CryptoFile(filePath: name, cryptoArgs: args)
            return ChatItem(
                chatDir: .directRcv,
                meta: CIMeta.getSample(id, Date(timeIntervalSince1970: 1_767_225_600 + Double(i) * 60), "", .rcvRead),
                content: .rcvMsgContent(msgContent: .image(text: "", image: "data:image/jpg;base64," + preview.base64EncodedString())),
                file: file
            )
        }
        defer {
            for item in items {
                if let name = item.file?.fileSource?.filePath {
                    try? FileManager.default.removeItem(at: getAppFilePath(name))
                }
            }
        }
        let im = ItemsModel(secondaryIMFilter: nil)
        im.reversedChatItems = items.reversed()
        let merged = MergedItems.create(im, [])
        let rows = ChatRows(chat: Chat(chatInfo: .direct(contact: Contact.sampleData)), im: im, mergedItems: merged, terminal: false)
        let scrollView = EndlessScrollView<MergedItem>(frame: .zero)
        let window = UIWindow(windowScene: windowScene)
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: ScrollRepresentable(scrollView: scrollView) { (i: Int, item: MergedItem) in
            rows.row(i, item)
                .environmentObject(ChatModel.shared)
                .environmentObject(appTheme)
        })
        window.frame = windowScene.screen.bounds
        window.isHidden = false
        settle()
        let before = memoryFootprint()
        let ledgerBefore = memoryLedger()
        let sampler = FootprintSampler()
        let cpuStart = processCPUSeconds()
        autoreleasepool {
            scrollView.updateItems(merged.items)
            settle()
        }
        var upSteps: [Double] = []
        var downSteps: [Double] = []
        var reachedOldest = 0
        var reachedNewest = 0
        var passEndsS: [Double] = [CACurrentMediaTime()]
        for _ in 0..<2 {
            while scrollView.listState.lastVisibleItemIndex < items.count - 1 && upSteps.count < 4000 {
                upSteps.append(scrollStep(scrollView, -80))
            }
            if scrollView.listState.lastVisibleItemIndex == items.count - 1 { reachedOldest += 1 }
            passEndsS.append(CACurrentMediaTime())
            while scrollView.listState.firstVisibleItemIndex > 0 && downSteps.count < 4000 {
                downSteps.append(scrollStep(scrollView, 80))
            }
            if scrollView.listState.firstVisibleItemIndex == 0 { reachedNewest += 1 }
            passEndsS.append(CACurrentMediaTime())
        }
        let cpuScroll = processCPUSeconds()
        let scrollPeak = sampler.peak()
        let ledgerScrolled = memoryLedger()
        for _ in 0..<10 {
            autoreleasepool {
                ChatModel.shared.objectWillChange.send()
                RunLoop.main.run(until: Date.now.addingTimeInterval(0.1))
            }
        }
        let cpuRefresh = processCPUSeconds()
        let lags = pictureLags()
        let visibleAtEnd = scrollView.listState.visibleItems.map { $0.item.id }
        let end = memoryFootprint()
        let ledgerEnd = memoryLedger()
        let cellsEnd = cellCounts(scrollView)
        let peak = sampler.stop()
        if let graph = env["MEMORY_GRAPH"], let addresses = ledgerEnd["traceFrames"] as? [String], !addresses.isEmpty {
            try "\(ProcessInfo.processInfo.processIdentifier) \(addresses.joined(separator: " "))\n".write(toFile: graph + ".pause", atomically: true, encoding: .utf8)
            let deadline = Date.now.addingTimeInterval(900)
            while !FileManager.default.fileExists(atPath: graph + ".resume") && Date.now < deadline {
                RunLoop.main.run(until: Date.now.addingTimeInterval(0.5))
            }
        }
        window.isHidden = true
        window.rootViewController = nil
        settle()
        let after = memoryFootprint()
        let ledgerAfter = memoryLedger()
        let cellsAfter = cellCounts(scrollView)
        releaseCells(scrollView)
        settle()
        let released = memoryFootprint()
        let ledgerReleased = memoryLedger()
        let cellsReleased = cellCounts(scrollView)
        let steps = upSteps + downSteps
        let result: [String: Any] = [
            "variant": env["MEMORY_VARIANT"] ?? "",
            "scenario": loaded ? "loaded" : "previews",
            "items": items.count,
            "fileBytes": fileBytes,
            "beforeMB": megabytes(before.current),
            "scrollPeakMB": megabytes(scrollPeak),
            "peakMB": megabytes(peak),
            "endMB": megabytes(end.current),
            "afterMB": megabytes(after.current),
            "releasedMB": megabytes(released.current),
            "ledgerPeakMB": megabytes(after.peak),
            "upSteps": upSteps.count,
            "downSteps": downSteps.count,
            "reachedOldest": reachedOldest,
            "reachedNewest": reachedNewest,
            "stepMedianMs": percentile(steps, 0.5) * 1000,
            "stepP95Ms": percentile(steps, 0.95) * 1000,
            "stepMaxMs": (steps.max() ?? 0) * 1000,
            "stepTotalMs": steps.reduce(0, +) * 1000,
            "scrollCpuS": cpuScroll - cpuStart,
            "refreshCpuS": cpuRefresh - cpuScroll,
            "ledgerBefore": ledgerBefore,
            "ledgerAtPeak": sampler.ledgerAtPeak(),
            "ledgerScrolled": ledgerScrolled,
            "ledgerEnd": ledgerEnd,
            "ledgerAfter": ledgerAfter,
            "ledgerReleased": ledgerReleased,
            "cellsEnd": cellsEnd,
            "cellsAfter": cellsAfter,
            "cellsReleased": cellsReleased,
            "lags": lags,
            "passEndsS": passEndsS,
            "visibleAtEnd": visibleAtEnd
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out)
        print("picture memory \(result)")
        XCTAssertEqual(reachedOldest, 2)
        XCTAssertEqual(reachedNewest, 2)
    }
}

@MainActor
private func scrollStep(_ scrollView: UIScrollView, _ dy: CGFloat) -> Double {
    autoreleasepool {
        let start = CACurrentMediaTime()
        scrollView.contentOffset.y += dy
        scrollView.setNeedsLayout()
        scrollView.layoutIfNeeded()
        CATransaction.flush()
        let time = CACurrentMediaTime() - start
        RunLoop.main.run(until: Date.now.addingTimeInterval(0.02))
        return time
    }
}

@MainActor
private func cellCounts(_ scrollView: EndlessScrollView<MergedItem>) -> [String: Int] {
    autoreleasepool {
        let visible = scrollView.listState.visibleItems.map { ObjectIdentifier($0.view) }
        let toReuse = scrollView.cellsToReuse.map { ObjectIdentifier($0) }
        let subviews = scrollView.subviews.filter { $0 is ReusableView }.map { ObjectIdentifier($0) }
        return [
            "live": liveCells(),
            "visible": visible.count,
            "toReuse": toReuse.count,
            "subviews": subviews.count,
            "reachable": Set(visible + toReuse + subviews).count,
            "hostChildren": (scrollView.next as? UIViewController)?.children.count ?? -1
        ]
    }
}

@MainActor
private func releaseCells(_ scrollView: EndlessScrollView<MergedItem>) {
    autoreleasepool {
        if let controller = scrollView.next as? UIViewController {
            for child in controller.children {
                child.willMove(toParent: nil)
                child.removeFromParent()
            }
        }
        scrollView.subviews.filter { $0 is ReusableView }.forEach { $0.removeFromSuperview() }
        scrollView.listState.visibleItems = []
        scrollView.cellsToReuse = []
    }
}

private func memoryPhoto(_ seed: Int, _ size: CGSize, quality: CGFloat) -> Data {
    var state = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
    func random() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat(state >> 11) / CGFloat(UInt64(1) << 53)
    }
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = 1
    format.opaque = true
    let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
        UIColor(hue: random(), saturation: 0.4, brightness: 0.8, alpha: 1).setFill()
        ctx.fill(CGRect(origin: .zero, size: size))
        for _ in 0..<500 {
            UIColor(hue: random(), saturation: random(), brightness: random(), alpha: 0.7).setFill()
            let side = size.width * random() / 6
            ctx.cgContext.fillEllipse(in: CGRect(x: size.width * random() - side / 2, y: size.height * random() - side / 2, width: side, height: side))
        }
    }
    return image.jpegData(compressionQuality: quality)!
}

private func memoryFootprint() -> (current: UInt64, peak: UInt64) {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? (info.phys_footprint, UInt64(info.ledger_phys_footprint_peak)) : (0, 0)
}

private func memoryLedger() -> [String: Any] {
    autoreleasepool {
        var ledger = frameLedger()
        let (reservations, committed, dirty) = sandboxReservations()
        ledger["sandboxInstances"] = reservations
        ledger["sandboxCommittedMB"] = megabytes(committed)
        ledger["sandboxDirtyMB"] = megabytes(dirty)
        ledger["footprintNowMB"] = megabytes(memoryFootprint().current)
        return ledger
    }
}

private func sandboxReservations() -> (count: Int, committed: UInt64, dirty: UInt64) {
    var regions: [(start: UInt64, size: UInt64, protection: vm_prot_t, dirty: UInt64)] = []
    var address: vm_address_t = 0
    var depth: natural_t = 0
    while true {
        var size: vm_size_t = 0
        var info = vm_region_submap_info_data_64_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_region_submap_info_data_64_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                vm_region_recurse_64(mach_task_self_, &address, &size, &depth, $0, &count)
            }
        }
        if result != KERN_SUCCESS { break }
        if info.is_submap != 0 {
            depth += 1
            continue
        }
        regions.append((UInt64(address), UInt64(size), info.protection, UInt64(info.pages_dirtied + info.pages_swapped_out) * UInt64(vm_page_size)))
        address += size
    }
    let reserved: UInt64 = (1 << 32) + (2 << 20)
    var found = 0
    var committed: UInt64 = 0
    var dirty: UInt64 = 0
    for guardRegion in regions where guardRegion.protection == 0 && guardRegion.size > (3 << 30) && guardRegion.size <= reserved {
        let start = guardRegion.start + guardRegion.size - reserved
        found += 1
        for region in regions where region.start >= start && region.start < guardRegion.start {
            committed += region.size
            dirty += region.dirty
        }
    }
    return (found, committed, dirty)
}

private func processCPUSeconds() -> Double {
    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000
}

private func megabytes(_ bytes: UInt64) -> Double {
    (Double(bytes) / 1_048_576 * 10).rounded() / 10
}

private func percentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
}

private final class FootprintSampler {
    private let lock = NSLock()
    private var running = true
    private var maximum: UInt64 = 0
    private var ledgerMaximum: UInt64 = 0
    private var ledger: [String: Any] = [:]

    init() {
        Thread.detachNewThread { [self] in
            while autoreleasepool(invoking: { sample() }) {
                usleep(1000)
            }
        }
    }

    private func sample() -> Bool {
        let current = memoryFootprint().current
        lock.lock()
        maximum = max(maximum, current)
        let record = current > ledgerMaximum + (1 << 20)
        let isRunning = running
        lock.unlock()
        if record {
            var snapshot = memoryLedger()
            snapshot["footprintMB"] = megabytes(current)
            lock.lock()
            ledgerMaximum = current
            ledger = snapshot
            lock.unlock()
        }
        return isRunning
    }

    func ledgerAtPeak() -> [String: Any] {
        lock.lock()
        defer { lock.unlock() }
        return ledger
    }

    func peak() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return maximum
    }

    func stop() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        running = false
        return maximum
    }
}
