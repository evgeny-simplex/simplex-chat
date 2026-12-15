
private func speedOperations() -> [(String, (URL) throws -> Void)] {
    [
        ("send", { url in
            guard case let .preparedImage(_, picture, _)? = UploadContent.loadImageFileFromURL(url: url), let file = savePreparedImage(picture) else {
                throw SpeedFailure(message: "not prepared")
            }
            removeFile(file.filePath)
        }),
        ("show, UIImage", showWithUIImage),
        ("show, sandbox", { url in
            guard case let .opened(frames) = openPicture(.file(url.path, nil)), frames.nextFrame() != nil else { throw SpeedFailure(message: "not shown") }
        })
    ]
}
