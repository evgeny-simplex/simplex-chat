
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
        for _ in 0..<2 {
            while scrollView.listState.lastVisibleItemIndex < items.count - 1 && upSteps.count < 4000 {
                upSteps.append(scrollStep(scrollView, -80))
            }
            if scrollView.listState.lastVisibleItemIndex == items.count - 1 { reachedOldest += 1 }
            while scrollView.listState.firstVisibleItemIndex > 0 && downSteps.count < 4000 {
                downSteps.append(scrollStep(scrollView, 80))
            }
            if scrollView.listState.firstVisibleItemIndex == 0 { reachedNewest += 1 }
        }
        let cpuScroll = processCPUSeconds()
        let scrollPeak = sampler.peak()
        for _ in 0..<10 {
            autoreleasepool {
                ChatModel.shared.objectWillChange.send()
                RunLoop.main.run(until: Date.now.addingTimeInterval(0.1))
            }
        }
        let cpuRefresh = processCPUSeconds()
        let end = memoryFootprint()
        let peak = sampler.stop()
        window.isHidden = true
        window.rootViewController = nil
        settle()
        let after = memoryFootprint()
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
            "refreshCpuS": cpuRefresh - cpuScroll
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

    init() {
        Thread.detachNewThread { [self] in
            while sample() {
                usleep(1000)
            }
        }
    }

    private func sample() -> Bool {
        let current = memoryFootprint().current
        lock.lock()
        defer { lock.unlock() }
        maximum = max(maximum, current)
        return running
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
