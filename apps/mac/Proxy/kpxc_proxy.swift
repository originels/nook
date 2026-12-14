import Darwin
import Foundation

// KeePassXC Native Messaging Proxy (`org.keepassxc.keepassxc_browser`) for Chrome, Brave, Arc, Edge, Firefox.
// Bridges 4-byte length-prefixed JSON on stdin/stdout to Mark's raw UNIX socket server.

private func localServerSocketPath() -> String {
    let size = confstr(_CS_DARWIN_USER_TEMP_DIR, nil, 0)
    if size > 0 && size <= 1024 {
        var buf = [CChar](repeating: 0, count: size)
        confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, size)
        var dir = String(cString: buf)
        if dir.hasSuffix("/") { dir.removeLast() }
        return dir + "/org.keepassxc.KeePassXC.BrowserServer"
    }
    var tmp = NSTemporaryDirectory()
    if tmp.hasSuffix("/") { tmp.removeLast() }
    return tmp + "/org.keepassxc.KeePassXC.BrowserServer"
}

private func connectUnixSocket(path: String) -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let pathBytes = Array(path.utf8CString)
    guard pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path) else {
        close(fd)
        return nil
    }
    withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
        ptr.withMemoryRebound(to: CChar.self, capacity: pathBytes.count) { dst in
            for i in 0..<pathBytes.count {
                dst[i] = pathBytes[i]
            }
        }
    }
    let addrLen = socklen_t(MemoryLayout<sa_family_t>.size + pathBytes.count)
    let res = withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sPtr in
            Darwin.connect(fd, sPtr, addrLen)
        }
    }
    if res == 0 {
        return fd
    }
    close(fd)
    return nil
}

private func launchMarkIfNeeded() {
    let home = NSHomeDirectory()
    let candidates = [
        "/Applications/Nook.app",
        home + "/Applications/Nook.app",
        home + "/Desktop/Nook.app",
    ]
    for path in candidates where FileManager.default.fileExists(atPath: path) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-ga", path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
        return
    }
}

private func readExactStdin(_ count: Int) -> Data? {
    var result = Data()
    result.reserveCapacity(count)
    var buf = [UInt8](repeating: 0, count: min(count, 65536))
    while result.count < count {
        let toRead = min(buf.count, count - result.count)
        let n = Darwin.read(STDIN_FILENO, &buf, toRead)
        if n > 0 {
            result.append(contentsOf: buf[0..<n])
        } else if n < 0 && errno == EINTR {
            continue
        } else {
            return nil
        }
    }
    return result
}

private func writeAll(fd: Int32, data: Data) -> Bool {
    return data.withUnsafeBytes { raw in
        guard let base = raw.baseAddress else { return true }
        var sent = 0
        while sent < data.count {
            let n = Darwin.write(fd, base.advanced(by: sent), data.count - sent)
            if n > 0 {
                sent += n
            } else if n < 0 && (errno == EINTR || errno == EAGAIN) {
                usleep(1000)
                continue
            } else {
                return false
            }
        }
        return true
    }
}

private func writeNativeFrame(_ payload: Data) {
    var length = UInt32(payload.count).littleEndian
    let header = Data(bytes: &length, count: 4)
    _ = writeAll(fd: STDOUT_FILENO, data: header)
    _ = writeAll(fd: STDOUT_FILENO, data: payload)
}

/// Extracts complete JSON object payloads from a buffered byte stream so coalesced server events
/// never merge into a single Native Messaging frame.
private func extractCompleteJSONObjects(from buffer: inout Data) -> [Data] {
    var objects: [Data] = []
    while !buffer.isEmpty {
        // Trim leading whitespace/newlines
        while let first = buffer.first, first == 0x20 || first == 0x0A || first == 0x0D || first == 0x09 {
            buffer.removeFirst()
        }
        guard !buffer.isEmpty else { break }
        guard buffer.first == 0x7B else { // '{'
            // Corrupt prefix byte — advance to next '{'
            if let idx = buffer.firstIndex(of: 0x7B) {
                buffer.removeSubrange(buffer.startIndex..<idx)
                continue
            } else {
                buffer.removeAll()
                break
            }
        }

        var depth = 0
        var inString = false
        var escaped = false
        var endIndex: Data.Index?

        for idx in buffer.indices {
            let b = buffer[idx]
            if escaped {
                escaped = false
                continue
            }
            if inString {
                if b == 0x5C { // '\'
                    escaped = true
                } else if b == 0x22 { // '"'
                    inString = false
                }
                continue
            }
            if b == 0x22 {
                inString = true
            } else if b == 0x7B { // '{'
                depth += 1
            } else if b == 0x7D { // '}'
                depth -= 1
                if depth == 0 {
                    endIndex = buffer.index(after: idx)
                    break
                }
            }
        }

        if let end = endIndex {
            objects.append(buffer.subdata(in: buffer.startIndex..<end))
            buffer.removeSubrange(buffer.startIndex..<end)
        } else {
            break
        }
    }
    return objects
}

@main
struct KeePassXCProxyMain {
    static func main() {
        signal(SIGPIPE, SIG_IGN)
        let socketPath = localServerSocketPath()

        var sockFD = connectUnixSocket(path: socketPath)
        if sockFD == nil {
            launchMarkIfNeeded()
            for _ in 0..<25 {
                usleep(100_000)
                if let fd = connectUnixSocket(path: socketPath) {
                    sockFD = fd
                    break
                }
            }
        }

        guard let fd = sockFD else {
            exit(1)
        }

        // Socket -> Stdout pump thread
        let outThread = Thread {
            var buf = Data()
            var chunk = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = Darwin.read(fd, &chunk, chunk.count)
                if n > 0 {
                    buf.append(contentsOf: chunk[0..<n])
                    let frames = extractCompleteJSONObjects(from: &buf)
                    for frame in frames {
                        writeNativeFrame(frame)
                    }
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            exit(0)
        }
        outThread.start()

        // Stdin -> Socket loop
        while let header = readExactStdin(4) {
            let length = header.withUnsafeBytes { ptr -> UInt32 in
                UInt32(littleEndian: ptr.load(as: UInt32.self))
            }
            if length == 0 || length > 1_048_576 {
                break
            }
            guard let msgData = readExactStdin(Int(length)) else { break }
            if !writeAll(fd: fd, data: msgData) {
                break
            }
        }

        close(fd)
        exit(0)
    }
}
