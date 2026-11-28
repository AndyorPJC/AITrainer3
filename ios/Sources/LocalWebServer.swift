import Foundation
import Darwin

/// 极简本地 HTTP 服务。
///
/// 为什么不用 `file://` 直接加载网页？
/// WKWebView 对 `file://` 页面不提供稳定的同源策略，localStorage 往往无法持久化，
/// 会导致做题记录丢失。这里把 App 包内的 `www` 目录通过 `http://127.0.0.1:固定端口`
/// 暴露出来，网页就拥有了稳定的 origin，localStorage / history / iframe 全部按正常网页行为工作。
/// 端口固定是为了保证每次启动的 origin 一致（端口变了，localStorage 就换了一份）。
final class LocalWebServer {

    static let shared = LocalWebServer()

    private let rootDirectory: URL
    private let queue = DispatchQueue(label: "com.aitrainer3.webserver", qos: .userInitiated, attributes: .concurrent)
    private var listenSocket: Int32 = -1
    private(set) var port: UInt16 = 0

    private init() {
        rootDirectory = Bundle.main.bundleURL.appendingPathComponent("www", isDirectory: true)
    }

    /// 启动服务，返回实际使用的端口。
    @discardableResult
    func start() -> UInt16? {
        if port != 0 { return port }

        let candidates: [UInt16] = [47821, 47822, 47823, 47824, 47825]
        for candidate in candidates where tryBind(port: candidate) {
            port = candidate
            Thread.detachNewThread { [weak self] in
                self?.acceptLoop()
            }
            return candidate
        }
        return nil
    }

    // MARK: - Socket

    private func tryBind(port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            close(fd)
            return false
        }
        guard Darwin.listen(fd, 32) == 0 else {
            close(fd)
            return false
        }
        listenSocket = fd
        return true
    }

    private func acceptLoop() {
        while true {
            var clientAddress = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &clientAddress) { pointer -> Int32 in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    Darwin.accept(listenSocket, socketAddress, &length)
                }
            }
            if client < 0 {
                if errno == EINTR { continue }
                break
            }
            queue.async { [weak self] in
                self?.handle(client: client)
            }
        }
    }

    private func handle(client: Int32) {
        defer { close(client) }

        // 对端提前断开时避免 SIGPIPE 让进程崩溃
        var noSigPipe: Int32 = 1
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var timeout = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var request = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let terminator = Data("\r\n\r\n".utf8)
        while request.count < 32768 {
            let received = recv(client, &buffer, buffer.count, 0)
            if received <= 0 { break }
            request.append(contentsOf: buffer[0..<received])
            if request.range(of: terminator) != nil { break }
        }

        guard let head = String(data: request, encoding: .utf8),
              let firstLine = head.components(separatedBy: "\r\n").first else {
            sendStatus(client, code: 400, reason: "Bad Request")
            return
        }

        let parts = firstLine.split(separator: " ")
        guard parts.count >= 2 else {
            sendStatus(client, code: 400, reason: "Bad Request")
            return
        }

        let method = String(parts[0]).uppercased()
        guard method == "GET" || method == "HEAD" else {
            sendStatus(client, code: 405, reason: "Method Not Allowed")
            return
        }

        var path = String(parts[1])
        if let index = path.firstIndex(of: "?") { path = String(path[..<index]) }
        if let index = path.firstIndex(of: "#") { path = String(path[..<index]) }
        path = path.removingPercentEncoding ?? path
        while path.hasPrefix("/") { path.removeFirst() }
        if path.isEmpty { path = "index.html" }

        guard !path.contains("..") else {
            sendStatus(client, code: 403, reason: "Forbidden")
            return
        }

        var fileURL = rootDirectory.appendingPathComponent(path)
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDirectory), isDirectory.boolValue {
            fileURL.appendPathComponent("index.html")
        }

        let rootPath = rootDirectory.standardizedFileURL.path
        guard fileURL.standardizedFileURL.path.hasPrefix(rootPath),
              let body = try? Data(contentsOf: fileURL) else {
            sendStatus(client, code: 404, reason: "Not Found")
            return
        }

        var header = "HTTP/1.1 200 OK\r\n"
        header += "Content-Type: \(Self.mimeType(for: fileURL.pathExtension))\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Cache-Control: no-cache, no-store, must-revalidate\r\n"
        header += "Connection: close\r\n\r\n"

        send(client, data: Data(header.utf8))
        if method == "GET" {
            send(client, data: body)
        }
    }

    @discardableResult
    private func send(_ socket: Int32, data: Data) -> Bool {
        var offset = 0
        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            guard let base = raw.baseAddress else { return true }
            while offset < data.count {
                let written = Darwin.send(socket, base.advanced(by: offset), data.count - offset, 0)
                if written <= 0 { return false }
                offset += written
            }
            return true
        }
    }

    private func sendStatus(_ socket: Int32, code: Int, reason: String) {
        let body = Data(reason.utf8)
        var header = "HTTP/1.1 \(code) \(reason)\r\n"
        header += "Content-Type: text/plain; charset=utf-8\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n\r\n"
        send(socket, data: Data(header.utf8))
        send(socket, data: body)
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "text/javascript; charset=utf-8"
        case "css": return "text/css; charset=utf-8"
        case "json", "webmanifest": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "svg": return "image/svg+xml"
        case "ico": return "image/x-icon"
        case "woff2": return "font/woff2"
        case "woff": return "font/woff"
        case "ttf": return "font/ttf"
        case "txt", "md": return "text/plain; charset=utf-8"
        default: return "application/octet-stream"
        }
    }
}
