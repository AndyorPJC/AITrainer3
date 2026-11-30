import Foundation
import Darwin

/// 极简本地 HTTP 服务。
///
/// 为什么不用 `file://` 直接加载网页？
/// WKWebView 对 `file://` 页面不提供稳定的同源策略，localStorage 往往无法持久化，
/// 会导致做题记录丢失。这里把 App 包内的 `www` 目录通过 `http://127.0.0.1:固定端口`
/// 暴露出来，网页就拥有了稳定的 origin，localStorage / history / iframe 全部按正常网页行为工作。
///
/// 端口固定还有一个更重要的原因：**origin 里包含端口**。端口一旦变化，浏览器就会
/// 认为是另一个网站，localStorage 里的做题记录会「凭空消失」。所以进程内重建服务时
/// 只在原端口上重试，绝不换端口。
///
/// 稳定性说明：App 长时间停留在后台时，iOS 可能回收监听 socket，`accept()` 会返回错误，
/// 过去的实现会因此直接退出循环，之后所有请求都失败（表现就是白屏 / 127.0.0.1 报错，
/// 只能杀进程重开）。现在：
/// - accept 循环对 ECONNABORTED / EMFILE 等瞬时错误只做退避重试，不会退出；
/// - 用 poll 带超时，每 1 秒检查一次代次号，重建时旧线程能自然退出；
/// - `ensureRunning()` 回到前台时做一次真实 TCP 连源自检，失效则原地重建。
final class LocalWebServer {

    static let shared = LocalWebServer()

    private let rootDirectory: URL
    private let workQueue = DispatchQueue(label: "com.aitrainer3.webserver.io",
                                          qos: .userInitiated,
                                          attributes: .concurrent)
    private let stateLock = NSRecursiveLock()

    private var listenSocket: Int32 = -1
    private var acceptRunning = false
    private var generation = 0
    private(set) var port: UInt16 = 0

    private static let candidatePorts: [UInt16] = [47821, 47822, 47823, 47824, 47825]

    private init() {
        rootDirectory = Bundle.main.bundleURL.appendingPathComponent("www", isDirectory: true)
    }

    // MARK: - Lifecycle

    /// 启动服务，返回实际使用的端口。
    @discardableResult
    func start() -> UInt16? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if acceptRunning, port != 0, canConnect(port) { return port }
        return restartLocked()
    }

    /// 自检并在需要时重建服务；回到前台 / 加载页面前调用。
    @discardableResult
    func ensureRunning() -> UInt16? {
        stateLock.lock()
        defer { stateLock.unlock() }
        if acceptRunning, port != 0, canConnect(port) { return port }
        return restartLocked()
    }

    private func restartLocked() -> UInt16? {
        // 让旧的 accept 线程在下一个 poll 周期发现代次变化并退出
        generation += 1
        if listenSocket >= 0 {
            close(listenSocket)
            listenSocket = -1
        }
        acceptRunning = false

        // 已经有过端口：只在同一个端口上重试，保证 origin 不变
        if port != 0 {
            let wanted = port
            for _ in 0..<8 {
                if bindAndStart(port: wanted) { return wanted }
                usleep(120_000)
            }
            return nil
        }

        for candidate in Self.candidatePorts where bindAndStart(port: candidate) {
            return candidate
        }
        return nil
    }

    private func bindAndStart(port desired: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = desired.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.bind(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0, Darwin.listen(fd, 32) == 0 else {
            close(fd)
            return false
        }

        listenSocket = fd
        port = desired
        acceptRunning = true
        generation += 1
        let currentGeneration = generation
        Thread.detachNewThread { [weak self] in
            self?.acceptLoop(generation: currentGeneration)
        }
        return true
    }

    // MARK: - Accept loop

    private func acceptLoop(generation gen: Int) {
        while true {
            stateLock.lock()
            let stillCurrent = gen == generation
            let fd = listenSocket
            stateLock.unlock()
            guard stillCurrent, fd >= 0 else { return }

            // 带超时的 poll：既能阻塞等待连接，又能定期检查是否需要退出
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 1000)
            if ready == 0 { continue }
            if ready < 0 {
                if errno == EINTR { continue }
                markStopped(gen)
                return
            }

            var clientAddress = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let client = withUnsafeMutablePointer(to: &clientAddress) { pointer -> Int32 in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                    Darwin.accept(fd, socketAddress, &length)
                }
            }

            if client < 0 {
                let code = errno
                if code == EINTR { continue }
                if code == ECONNABORTED || code == EPROTO { continue }
                if code == EMFILE || code == ENFILE || code == ENOBUFS || code == ENOMEM {
                    usleep(80_000)
                    continue
                }
                // EBADF / EINVAL：socket 已被系统回收，交给 ensureRunning() 重建
                markStopped(gen)
                return
            }

            workQueue.async { [weak self] in
                self?.handle(client: client)
            }
        }
    }

    private func markStopped(_ gen: Int) {
        stateLock.lock()
        if gen == generation { acceptRunning = false }
        stateLock.unlock()
    }

    /// 真实连一次本地端口，确认服务真的能响应（比只看变量可靠）
    private func canConnect(_ port: UInt16) -> Bool {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        let result = withUnsafePointer(to: &addr) { pointer -> Int32 in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socketAddress in
                Darwin.connect(fd, socketAddress, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if result == 0 { return true }
        guard errno == EINPROGRESS else { return false }

        var descriptor = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        guard poll(&descriptor, 1, 400) > 0 else { return false }

        var socketError: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &socketError, &length) == 0 else { return false }
        return socketError == 0
    }

    // MARK: - Request handling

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
