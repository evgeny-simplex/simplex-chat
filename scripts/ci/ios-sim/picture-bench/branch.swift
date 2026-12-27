
private let BENCH_SHARE_MEMORY_MB = 64

private func benchSetPreviewCacheLimit(_ bytes: Int) throws {
    imageCache.totalCostLimit = bytes
}

private func benchShare(_ url: URL) async -> String {
    switch preparePicture(url, previewMaxSize: 14000, shareMemoryMB: BENCH_SHARE_MEMORY_MB) {
    case let .prepared(picture?, _):
        guard let data = Data(base64Encoded: picture), let file = savePreparedImage(data) else { return "not saved" }
        removeFile(file.filePath)
        return "prepared"
    case .tooLarge:
        return "too large"
    case let other:
        return "\(other)"
    }
}
