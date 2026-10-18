import Foundation

/// Uses only a user-selected loopback debugging endpoint. Never launches a browser.
enum BrowserHeapReader {
    struct Target: Decodable, Sendable {
        let id: String
        let type: String
        let url: String
        let webSocketDebuggerUrl: String?
    }
    struct Readings: Sendable { var heaps: [String: TabHeap] = [:]; var messages: [String] = [] }
    static func read(tabs: [BrowserTabItem], ports: [String: Int]) async -> Readings {
        var result = Readings()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 5
        configuration.connectionProxyDictionary = [:]
        let session = URLSession(configuration: configuration, delegate: LoopbackOnlyDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        for browser in ports.keys.sorted() {
            guard !Task.isCancelled else { break }
            guard let port = ports[browser], (1...65535).contains(port),
                  let url = URL(string: "http://127.0.0.1:\(port)/json/list") else {
                result.messages.append("\(browser): enter a port between 1 and 65535."); continue
            }
            do {
                let (data, response) = try await session.data(from: url)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let targets = try JSONDecoder().decode([Target].self, from: data).filter { $0.type == "page" }
                let browserTabs = tabs.filter { $0.browser == browser }
                // URL-only matching is deliberately rejected when either side has duplicates.
                let targetsByURL = Dictionary(grouping: targets, by: \.url)
                let tabsByURL = Dictionary(grouping: browserTabs, by: \.url)
                let matches = browserTabs.compactMap { tab -> (String, Target)? in
                    guard tabsByURL[tab.url]?.count == 1, let ts = targetsByURL[tab.url], ts.count == 1 else { return nil }
                    return (tab.id, ts[0])
                }
                // Bound concurrent inspector connections to avoid burdening the browser.
                for offset in stride(from: 0, to: matches.count, by: 6) {
                    guard !Task.isCancelled else { break }
                    await withTaskGroup(of: (String, TabHeap?).self) { group in
                        for (id, target) in matches[offset..<min(offset + 6, matches.count)] {
                            group.addTask { (id, await measure(target, port: port, session: session)) }
                        }
                        for await (id, heap) in group { if let heap { result.heaps[id] = heap } }
                    }
                }
                let measured = browserTabs.filter { result.heaps[$0.id] != nil }.count
                result.messages.append("\(BrowserTabsModule.browserName(browser)): measured \(measured) of \(browserTabs.count) tabs. Unmatched, duplicate or restricted pages are unavailable.")
            } catch {
                result.messages.append("\(BrowserTabsModule.browserName(browser)): no usable debugging connection at 127.0.0.1:\(port). \(error.localizedDescription)")
            }
        }
        return result
    }
    private static func measure(_ target: Target, port: Int, session: URLSession) async -> TabHeap? {
        guard !Task.isCancelled else { return nil }
        guard let address = target.webSocketDebuggerUrl, var parts = URLComponents(string: address),
              parts.scheme == "ws", ["127.0.0.1", "localhost", "::1", "[::1]"].contains(parts.host ?? ""),
              parts.port == port else { return nil }
        parts.host = "127.0.0.1"
        guard let url = parts.url else { return nil }
        let socket = session.webSocketTask(with: url)
        socket.resume()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { socket.cancel(with: .goingAway, reason: nil) }
        }
        defer { timeout.cancel(); socket.cancel(with: .normalClosure, reason: nil) }
        do {
            let heap = try await call(socket, id: 1, method: "Runtime.getHeapUsage")
            guard let used = heap["usedSize"] as? Double, let total = heap["totalSize"] as? Double,
                  used.isFinite, total.isFinite, used >= 0, total >= used,
                  total < Double(Int64.max) else { return nil }
            let dom = try? await call(socket, id: 2, method: "Memory.getDOMCounters")
            return TabHeap(used: used, allocated: total, nodes: dom?["nodes"] as? Int,
                           documents: dom?["documents"] as? Int, listeners: dom?["jsEventListeners"] as? Int)
        } catch { return nil }
    }
    private static func call(_ socket: URLSessionWebSocketTask, id: Int, method: String) async throws -> [String: Any] {
        let data = try JSONSerialization.data(withJSONObject: ["id": id, "method": method])
        try await socket.send(.string(String(decoding: data, as: UTF8.self)))
        for _ in 0..<30 {
            let message = try await socket.receive()
            let data: Data
            switch message { case .data(let d): data = d; case .string(let s): data = Data(s.utf8); @unknown default: throw URLError(.cannotParseResponse) }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], json["id"] as? Int == id else { continue }
            guard let result = json["result"] as? [String: Any] else { throw URLError(.cannotParseResponse) }
            return result
        }
        throw URLError(.cannotParseResponse)
    }
}

private final class LoopbackOnlyDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Debug endpoints must not redirect local inspection to a remote service.
        completionHandler(nil)
    }
}
