private func speedOperations() -> [(String, (URL) throws -> Void)] {
    [
        ("send", { url in
            guard case let .preparedImage(_, picture, _)? = UploadContent.loadImageFileFromURL(url: url), let file = savePreparedImage(picture) else {
                throw SpeedFailure(message: "not prepared")
            }
            removeFile(file.filePath)
        }),
        ("show, UIImage", showWithUIImage),
        ("show, sandbox", { url in try showWithSandbox(url, picked: false) }),
        ("show, sandbox, picked limits", { url in try showWithSandbox(url, picked: true) })
    ]
}

private func showWithSandbox(_ url: URL, picked: Bool) throws {
    switch openPicture(.file(url.path, nil), picked: picked) {
    case let .opened(frames):
        guard frames.nextFrame() != nil else { throw SpeedFailure(message: "no frame of \(frames.width) x \(frames.height)") }
    case .unsupported: throw SpeedFailure(message: "unsupported")
    case .refused: throw SpeedFailure(message: "refused")
    case .failed: throw SpeedFailure(message: "failed")
    }
}
