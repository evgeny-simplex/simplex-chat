
private func speedOperations() -> [(String, (URL) throws -> Void)] {
    [
        ("send", { url in
            guard case let .imageFile(_, temp)? = UploadContent.loadImageFileFromURL(url: url) else { throw SpeedFailure(message: "not loaded") }
            defer { try? FileManager.default.removeItem(at: temp) }
            guard resizeImageFileToStrSize(temp, maxDataSize: 14000) != nil, let file = saveImageFile(temp) else { throw SpeedFailure(message: "not prepared") }
            removeFile(file.filePath)
        }),
        ("show, UIImage", showWithUIImage)
    ]
}
