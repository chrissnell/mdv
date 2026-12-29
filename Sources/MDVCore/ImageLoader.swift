import AppKit
import ImageIO

/// Fetches and decodes images off the main thread, within limits a document can't exceed.
enum ImageLoader {
    static let maxBytes = 50 << 20
    private static let maxPixels = 250_000_000.0
    private static let maxSide = 4096       // larger bitmaps are scaled down before display
    private static let queue = DispatchQueue(label: "dev.mdv.images", qos: .userInitiated, attributes: .concurrent)
    /// Nothing is kept between launches, so a server can't recognise a reader by cookies or cached files.
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()

    /// Calls back on the main queue, with nil if the image can't be used.
    static func load(_ url: URL, limit: Int = maxBytes, _ done: @escaping (NSImage?) -> Void) {
        func finish(_ data: Data?) {
            queue.async {
                let image = data.flatMap(decode)
                DispatchQueue.main.async { done(image) }
            }
        }
        if url.isFileURL {
            queue.async { finish(read(url, limit: limit)) }
        } else {
            let task = session.dataTask(with: url)
            task.delegate = Download(limit: limit, finish)
            task.resume()
        }
    }

    /// Regular files only: devices and pipes may never end.
    static func read(_ url: URL, limit: Int) -> Data? {
        var info = stat()
        guard stat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else { return nil }
        return try? Data(contentsOf: url)
    }

    static func decode(_ data: Data) -> NSImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil),
           let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = info[kCGImagePropertyPixelWidth] as? Double, let height = info[kCGImagePropertyPixelHeight] as? Double {
            guard width * height <= maxPixels else { return nil }
            if max(width, height) > Double(maxSide) {
                let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                               kCGImageSourceThumbnailMaxPixelSize: maxSide] as [CFString: Any]
                guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
                // Keep the size the full image would have had, which depends on its DPI.
                let natural = NSImage(data: data)?.size ?? NSSize(width: width, height: height)
                let scale = max(natural.width, natural.height) / CGFloat(max(small.width, small.height))
                let bitmap = NSBitmapImageRep(cgImage: small)
                bitmap.size = NSSize(width: CGFloat(small.width) * scale, height: CGFloat(small.height) * scale)
                let image = NSImage(size: bitmap.size)
                image.addRepresentation(bitmap)
                return image
            }
        }
        return NSImage(data: data).flatMap { $0.isValid ? $0 : nil }
    }

    /// Collects a response, giving up once it passes the limit.
    private final class Download: NSObject, URLSessionDataDelegate {
        private let limit: Int
        private let done: (Data?) -> Void
        private var data = Data()

        init(limit: Int, _ done: @escaping (Data?) -> Void) { self.limit = limit; self.done = done }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(response.expectedContentLength > Int64(limit) ? .cancel : .allow)
        }
        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            data.append(chunk)
            if data.count > limit { data = Data(); dataTask.cancel() }
        }
        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            done(error == nil ? data : nil)
        }
    }
}
