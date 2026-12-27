
final class PictureBenchTests: XCTestCase {
    @MainActor
    func testScroll() throws {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: try XCTUnwrap(env["BENCH_OUT"]))
        let count = try XCTUnwrap(Int(env["BENCH_ITEMS"] ?? ""))
        let loaded = env["BENCH_LOADED"] == "1"
        if let mib = env["BENCH_PREVIEW_CACHE_MIB"] {
            try benchSetPreviewCacheLimit(XCTUnwrap(Int(mib)) << 20)
        }
        let windowScene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let deadline = Date.now.addingTimeInterval(60)
        while !hasChatCtrl() && Date.now < deadline {
            RunLoop.main.run(until: Date.now.addingTimeInterval(0.2))
        }
        try XCTSkipUnless(hasChatCtrl(), "chat controller not initialized")
        try FileManager.default.createDirectory(at: getAppFilesDirectory(), withIntermediateDirectories: true)
        settle()
        let theme = snapshotTheme(false)
        CurrentColors = theme
        let appTheme = theme.toAppTheme()
        let items = try (0..<count).map { (i: Int) -> ChatItem in
            let landscape = i % 2 == 0
            let name = "picture-bench-\(i).jpg"
            let (data, preview) = autoreleasepool {
                (
                    benchPhoto(i, landscape ? CGSize(width: 1744, height: 1308) : CGSize(width: 1308, height: 1744), quality: 0.75),
                    benchPhoto(i, landscape ? CGSize(width: 560, height: 420) : CGSize(width: 420, height: 560), quality: 0.2)
                )
            }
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
        let before = benchFootprint()
        let sampler = BenchFootprintSampler()
        autoreleasepool {
            scrollView.updateItems(merged.items)
            settle()
        }
        var steps: [Double] = []
        var reachedOldest = 0
        var reachedNewest = 0
        for _ in 0..<2 {
            while scrollView.listState.lastVisibleItemIndex < items.count - 1 && steps.count < 20_000 {
                steps.append(benchScrollStep(scrollView, -80))
            }
            if scrollView.listState.lastVisibleItemIndex == items.count - 1 { reachedOldest += 1 }
            while scrollView.listState.firstVisibleItemIndex > 0 && steps.count < 20_000 {
                steps.append(benchScrollStep(scrollView, 80))
            }
            if scrollView.listState.firstVisibleItemIndex == 0 { reachedNewest += 1 }
        }
        for _ in 0..<10 {
            autoreleasepool {
                ChatModel.shared.objectWillChange.send()
                RunLoop.main.run(until: Date.now.addingTimeInterval(0.1))
            }
        }
        let end = benchFootprint()
        let peak = sampler.stop()
        let sandboxDirty = benchSandboxDirty()
        window.isHidden = true
        window.rootViewController = nil
        let result: [String: Any] = [
            "test": "scroll",
            "variant": env["BENCH_VARIANT"] ?? "",
            "scenario": loaded ? "loaded" : "previews",
            "items": items.count,
            "beforeMiB": benchMiB(before),
            "peakMiB": benchMiB(peak),
            "endMiB": benchMiB(end),
            "steps": steps.count,
            "stepMedianMs": benchPercentile(steps, 0.5) * 1000,
            "stepP95Ms": benchPercentile(steps, 0.95) * 1000,
            "stepMaxMs": (steps.max() ?? 0) * 1000,
            "sandboxDirtyMiB": benchMiB(sandboxDirty),
            "reachedOldest": reachedOldest,
            "reachedNewest": reachedNewest
        ]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out)
        print("picture bench \(result)")
        XCTAssertEqual(reachedOldest, 2)
        XCTAssertEqual(reachedNewest, 2)
    }

    func testSharedPictures() async throws {
        let env = ProcessInfo.processInfo.environment
        let out = URL(fileURLWithPath: try XCTUnwrap(env["BENCH_OUT"]))
        let dir = URL(fileURLWithPath: try XCTUnwrap(env["BENCH_PICTURES"]), isDirectory: true)
        let deadline = Date.now.addingTimeInterval(60)
        while !hasChatCtrl() && Date.now < deadline {
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        try XCTSkipUnless(hasChatCtrl(), "chat controller not initialized")
        try FileManager.default.createDirectory(at: getAppFilesDirectory(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: getTempFilesDirectory(), withIntermediateDirectories: true)
        let pictures = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "png" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        XCTAssertFalse(pictures.isEmpty)
        var results: [[String: Any]] = []
        for picture in pictures {
            try await Task.sleep(nanoseconds: 1_000_000_000)
            let before = benchFootprint()
            let sampler = BenchFootprintSampler()
            let start = CACurrentMediaTime()
            let outcome = await benchShare(picture)
            let ms = (CACurrentMediaTime() - start) * 1000
            let peak = sampler.stop()
            let result: [String: Any] = ["picture": picture.deletingPathExtension().lastPathComponent, "ms": ms, "beforeMiB": benchMiB(before), "peakMiB": benchMiB(peak), "outcome": outcome]
            print("picture bench \(result)")
            results.append(result)
        }
        let result: [String: Any] = ["test": "share", "variant": env["BENCH_VARIANT"] ?? "", "pictures": results]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: out)
    }
}

@MainActor
private func benchScrollStep(_ scrollView: UIScrollView, _ dy: CGFloat) -> Double {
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

private func benchPhoto(_ seed: Int, _ size: CGSize, quality: CGFloat) -> Data {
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

private func benchFootprint() -> UInt64 {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return result == KERN_SUCCESS ? info.phys_footprint : 0
}

private func benchSandboxDirty() -> UInt64 {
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
    var dirty: UInt64 = 0
    for guardRegion in regions where guardRegion.protection == 0 && guardRegion.size > (3 << 30) && guardRegion.size <= reserved {
        let start = guardRegion.start + guardRegion.size - reserved
        for region in regions where region.start >= start && region.start < guardRegion.start {
            dirty += region.dirty
        }
    }
    return dirty
}

private func benchMiB(_ bytes: UInt64) -> Double {
    (Double(bytes) / 1_048_576 * 10).rounded() / 10
}

private func benchPercentile(_ values: [Double], _ p: Double) -> Double {
    let sorted = values.sorted()
    return sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * p))]
}

private final class BenchFootprintSampler {
    private let lock = NSLock()
    private var running = true
    private var maximum: UInt64 = 0

    init() {
        Thread.detachNewThread { [self] in
            while sample() {
                usleep(1000)
            }
        }
    }

    private func sample() -> Bool {
        let current = benchFootprint()
        lock.lock()
        defer { lock.unlock() }
        maximum = max(maximum, current)
        return running
    }

    func stop() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        running = false
        return max(maximum, benchFootprint())
    }
}
