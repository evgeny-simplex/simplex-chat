
private func benchSetPreviewCacheLimit(_ bytes: Int) throws {
    throw XCTSkip("master's preview cache is private")
}

private func benchShare(_ url: URL) async -> String {
    guard let image = downsampleImage(at: url, to: 2000), let file = saveImage(image) else { return "refused" }
    defer { removeFile(file.filePath) }
    return await resizeImageToStrSize(image, maxDataSize: 14000) == nil ? "refused" : "prepared"
}
