import Foundation
import Network

/// One Claude invocation owns one listener and credential. An inbound request can
/// neither choose the upstream URL nor override the model selected in Settings.
final class DeepSeekProtocolBridge: @unchecked Sendable {
    typealias Object = [String: Any]
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local.oddot.deepseek.bridge")
    private let upstream: DeepSeekHarness.Config
    private let session = DeepSeekHTTP.session()
    private var clients = [ObjectIdentifier: (NWConnection, Task<Void, Never>)]()
    private var ready: CheckedContinuation<Void, Error>?
    private var stopped = false
    let token = UUID().uuidString + UUID().uuidString
    private(set) var baseURL = ""

    private init(_ config: DeepSeekHarness.Config) throws {
        upstream = config
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    static func start(_ config: DeepSeekHarness.Config) async throws -> DeepSeekProtocolBridge? {
        guard config.wireFormat != .anthropicMessages else { return nil }
        let bridge = try DeepSeekProtocolBridge(config)
        try await bridge.listen()
        return bridge
    }

    private func listen() async throws {
        try await withCheckedThrowingContinuation { continuation in
            ready = continuation
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, !self.stopped, self.clients.count < 32 else { connection.cancel(); return }
                let id = ObjectIdentifier(connection)
                connection.start(queue: self.queue)
                let task = Task {
                    await self.serve(connection)
                    self.queue.async {
                        self.clients[id] = nil
                        connection.cancel()
                    }
                }
                self.clients[id] = (connection, task)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    if let port = self.listener.port {
                        self.baseURL = "http://127.0.0.1:\(port.rawValue)"
                        self.ready?.resume()
                        self.ready = nil
                        return
                    }
                case .failed, .cancelled, .waiting: break
                default: return
                }
                self.ready?.resume(throwing: WorkIssue.launch)
                self.ready = nil
                self.stop()
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        queue.async { [self] in
            guard !stopped else { return }
            stopped = true
            listener.cancel()
            for (connection, task) in clients.values {
                task.cancel()
                connection.cancel()
            }
            clients.removeAll()
            session.invalidateAndCancel()
        }
    }

    private struct Failure: Error {
        let status: Int
        let message: String
        init(_ status: Int = 502, _ message: String = "Invalid upstream response") {
            self.status = status
            self.message = message
        }
        var json: Object {
            let type: String = switch status {
            case 401: "authentication_error"
            case 403: "permission_error"
            case 404: "not_found_error"
            case 413: "request_too_large"
            case 429: "rate_limit_error"
            case 400..<500: "invalid_request_error"
            default: "api_error"
            }
            return ["type": "error", "error": ["type": type, "message": message]]
        }
    }

    private func read(_ connection: NWConnection) async throws -> Object {
        // Bound unauthenticated idle connections and slow partial request bodies.
        let deadline = DispatchWorkItem { [weak connection] in connection?.cancel() }
        queue.asyncAfter(deadline: .now() + 30, execute: deadline)
        defer { deadline.cancel() }
        var buffer = Data(), offset = 0, length = 0
        let separator = Data("\r\n\r\n".utf8)
        while true {
            let chunk: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                    if let data, !data.isEmpty { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: Failure(400, "Incomplete request")) }
                }
            }
            buffer.append(chunk)
            if offset == 0 {
                guard let split = buffer.range(of: separator) else {
                    if buffer.count > 32768 { throw Failure(413, "Headers too large") }
                    continue
                }
                offset = split.upperBound
                let lines = String(decoding: buffer[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
                let first = lines[0].split(separator: " ")
                guard first.count == 3, first[0] == "POST",
                      let path = first[1].split(separator: "?").first, path == "/v1/messages" || path == "/messages"
                else { throw Failure(404, "Unsupported route") }
                var headers = [String: String]()
                for line in lines.dropFirst() {
                    let pair = line.split(separator: ":", maxSplits: 1)
                    if pair.count == 2 {
                        headers[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
                    }
                }
                guard headers["authorization"] == "Bearer " + token else { throw Failure(401, "Invalid bridge token") }
                guard let size = headers["content-length"].flatMap(Int.init), size > 0,
                      headers["transfer-encoding"] == nil else { throw Failure(400, "Expected Content-Length") }
                guard size <= 64 * 1024 * 1024 else { throw Failure(413, "Request too large") }
                length = size
            }
            if buffer.count >= offset + length {
                guard let object = try? JSONSerialization.jsonObject(with: buffer[offset..<(offset + length)]) as? Object
                else { throw Failure(400, "Invalid JSON") }
                return object
            }
        }
    }

    private func send(_ data: Data, to connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) }
                else { continuation.resume() }
            })
        }
    }

    private func json(_ value: Object, status: Int, to connection: NWConnection) async throws {
        let body = try JSONSerialization.data(withJSONObject: value)
        let header = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        try await send(Data(header.utf8) + body, to: connection)
    }

    private func serve(_ connection: NWConnection) async {
        var streaming = false
        do {
            let body = try await read(connection)
            let format = upstream.wireFormat
            let wantsStream = body["stream"] as? Bool == true
            let outgoing = try Self.translate(body, format: format, model: upstream.model)
            var request = try format.request(baseURL: upstream.baseURL, apiKey: upstream.apiKey, body: outgoing)
            request.timeoutInterval = 600
            request.setValue(wantsStream ? "text/event-stream" : "application/json", forHTTPHeaderField: "Accept")
            let (bytes, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw Failure() }
            guard (200..<300).contains(http.statusCode) else {
                // Do not echo an arbitrary upstream body (some providers echo credentials).
                let status = (400...599).contains(http.statusCode) ? http.statusCode : 502
                throw Failure(status, "Provider HTTP \(http.statusCode) · \(format.badge)")
            }
            var output = Message(model: upstream.model)
            if http.mimeType == "text/event-stream" {
                for try await line in bytes.lines {
                    try Task.checkCancellation()
                    if !line.hasPrefix("data:") { continue }
                    let raw = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if raw == "[DONE]" { output.finished = true; break }
                    guard let event = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? Object else { throw Failure() }
                    try output.consume(event, format: format)
                    if wantsStream {
                        if !streaming {
                            try await send(Self.streamHeader, to: connection)
                            streaming = true
                        }
                        let frame = try output.drain()
                        if !frame.isEmpty { try await send(frame, to: connection) }
                    }
                    if format == .openaiResponses && output.finished { break }
                }
                guard output.finished else { throw Failure(502, "Incomplete upstream stream") }
            } else {
                var data = Data()
                for try await byte in bytes {
                    guard data.count < 32 * 1024 * 1024 else { throw Failure() }
                    data.append(byte)
                }
                guard let object = try? JSONSerialization.jsonObject(with: data) as? Object else { throw Failure() }
                try output.consume(object, format: format)
            }
            try output.finish()
            if wantsStream {
                if !streaming { try await send(Self.streamHeader, to: connection); streaming = true }
                try await send(try output.drain(), to: connection)
            } else {
                try await json(output.json, status: 200, to: connection)
            }
        } catch {
            let failure = error as? Failure ?? Failure(502, "Upstream network error")
            if streaming { try? await send(try Message.sse(failure.json), to: connection) }
            else { try? await json(failure.json, status: failure.status, to: connection) }
        }
    }
    private static let streamHeader = Data("HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-cache\r\nConnection: close\r\n\r\n".utf8)
}

private extension DeepSeekProtocolBridge {
    static func text(_ content: Any?) -> String {
        if let value = content as? String { return value }
        return (content as? [Object] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }

    static func translate(_ body: Object, format: DeepSeekWireFormat, model: String) throws -> Object {
        guard let messages = body["messages"] as? [Object] else { throw Failure(400, "Expected messages") }
        let responses = format == .openaiResponses
        let streaming = body["stream"] as? Bool == true
        var request: Object = ["model": model, "stream": streaming]
        var items = [Object]()
        let system = text(body["system"])
        if !system.isEmpty {
            if responses { request["instructions"] = system }
            else { items.append(["role": "system", "content": system]) }
        }
        if responses { request["store"] = false }
        else if streaming { request["stream_options"] = ["include_usage": true] }
        request[responses ? "max_output_tokens" : "max_tokens"] = body["max_tokens"]
        request["temperature"] = body["temperature"]
        request["top_p"] = body["top_p"]
        if !responses { request["stop"] = body["stop_sequences"] }

        for message in messages {
            guard let role = message["role"] as? String, role == "user" || role == "assistant"
            else { throw Failure(400, "Invalid message role") }
            if let string = message["content"] as? String {
                items.append(["role": role, "content": string])
                continue
            }
            var parts = [Object](), calls = [Object](), reasoning = ""
            func flush() {
                guard !parts.isEmpty || !calls.isEmpty else { return }
                var item: Object = ["role": role]
                if parts.allSatisfy({ $0["text"] is String }) { item["content"] = text(parts) }
                else { item["content"] = parts }
                if !calls.isEmpty { item["tool_calls"] = calls }
                if !responses && role == "assistant" && !reasoning.isEmpty { item["reasoning_content"] = reasoning }
                items.append(item)
                parts.removeAll()
                calls.removeAll()
            }
            for block in message["content"] as? [Object] ?? [] {
                switch block["type"] as? String {
                case "text":
                    parts.append(["type": responses ? "input_text" : "text", "text": block["text"] as? String ?? ""])
                case "thinking":
                    reasoning += block["thinking"] as? String ?? ""
                case "image":
                    guard let source = block["source"] as? Object else { throw Failure(400, "Invalid image") }
                    let url: String
                    if let link = source["url"] as? String { url = link }
                    else if let data = source["data"] as? String, let mime = source["media_type"] as? String {
                        url = "data:\(mime);base64,\(data)"
                    } else { throw Failure(400, "Invalid image source") }
                    if responses { parts.append(["type": "input_image", "image_url": url]) }
                    else { parts.append(["type": "image_url", "image_url": ["url": url]]) }
                case "tool_use":
                    guard let id = block["id"] as? String, let name = block["name"] as? String
                    else { throw Failure(400, "Invalid tool call") }
                    let data = try JSONSerialization.data(withJSONObject: block["input"] as? Object ?? [:])
                    let args = String(decoding: data, as: UTF8.self)
                    if responses {
                        flush()
                        items.append(["type": "function_call", "name": name, "call_id": id, "arguments": args])
                    } else {
                        calls.append(["type": "function", "id": id, "function": ["name": name, "arguments": args]])
                    }
                case "tool_result":
                    guard let id = block["tool_use_id"] as? String else { throw Failure(400, "Invalid tool result") }
                    let result = text(block["content"])
                    if responses { items.append(["type": "function_call_output", "call_id": id, "output": result]) }
                    else { items.append(["role": "tool", "tool_call_id": id, "content": result]) }
                default: break
                }
            }
            flush()
        }
        request[responses ? "input" : "messages"] = items
        let tools: [Object] = (body["tools"] as? [Object] ?? []).compactMap { tool in
            guard let name = tool["name"] as? String else { return nil }
            var schema: Object = ["name": name, "parameters": tool["input_schema"] ?? ["type": "object"]]
            schema["description"] = tool["description"]
            if responses { schema["type"] = "function"; return schema }
            return ["type": "function", "function": schema]
        }
        if !tools.isEmpty {
            request["tools"] = tools
            if let choice = body["tool_choice"] as? Object, let type = choice["type"] as? String {
                if let name = choice["name"] as? String, type == "tool" {
                    if responses { request["tool_choice"] = ["type": "function", "name": name] }
                    else { request["tool_choice"] = ["type": "function", "function": ["name": name]] as Object }
                } else { request["tool_choice"] = type == "any" ? "required" : type }
                if choice["disable_parallel_tool_use"] as? Bool == true { request["parallel_tool_calls"] = false }
            }
        }
        return request
    }
}

// Accumulate the canonical Anthropic blocks and emit incremental SSE from the
// same state machine. Tool calls may interleave upstream, but Anthropic blocks
// must be contiguous, so subsequent parallel calls are queued until the first ends.
private extension DeepSeekProtocolBridge {
    struct Message {
        private struct Call {
            var id = ""
            var name = ""
            var arguments = ""
            var sent = false
        }
        let model: String
        private let id = "msg_" + UUID().uuidString
        private var input = 0, output = 0
        private var blocks = [Object]()
        private var calls = [Int: Call]()
        private var currentCall: Int?
        private var kind = ""
        private var pending = [Object]()
        private var started = false
        private var limit = false
        private var receivedParts = Set<String>()
        var finished = false

        init(model: String) { self.model = model }
        private var reason: String { limit ? "max_tokens" : (calls.isEmpty ? "end_turn" : "tool_use") }
        private var usage: Object { ["input_tokens": input, "output_tokens": output] }
        var json: Object {
            ["id": id, "type": "message", "role": "assistant", "model": model, "content": blocks,
             "stop_reason": reason, "stop_sequence": NSNull(), "usage": usage]
        }
        static func sse(_ object: Object) throws -> Data {
            let data = try JSONSerialization.data(withJSONObject: object)
            return Data("event: \(object["type"] as? String ?? "error")\ndata: ".utf8) + data + Data("\n\n".utf8)
        }
        mutating func drain() throws -> Data {
            var data = Data()
            if !started {
                started = true
                var start = json
                start["content"] = [Object]()
                start["stop_reason"] = NSNull()
                start["usage"] = ["input_tokens": input, "output_tokens": 0]
                data.append(try Self.sse(["type": "message_start", "message": start]))
            }
            for event in pending { data.append(try Self.sse(event)) }
            pending.removeAll(keepingCapacity: true)
            return data
        }

        private mutating func closeBlock() {
            if !kind.isEmpty {
                pending.append(["type": "content_block_stop", "index": blocks.count - 1])
                kind = ""
                currentCall = nil
            }
        }
        private mutating func open(_ type: String, _ fields: Object) {
            closeBlock()
            kind = type
            var block = fields
            block["type"] = type
            pending.append(["type": "content_block_start", "index": blocks.count, "content_block": block])
            blocks.append(block)
        }
        private mutating func delta(_ type: String, _ key: String, _ value: String) {
            guard !value.isEmpty else { return }
            pending.append(["type": "content_block_delta", "index": blocks.count - 1,
                            "delta": ["type": type, key: value]])
        }
        private mutating func append(_ value: String?, thinking: Bool = false) {
            guard let value, !value.isEmpty else { return }
            let type = thinking ? "thinking" : "text"
            if kind != type { open(type, [type: ""]) }
            let index = blocks.count - 1
            blocks[index][type] = (blocks[index][type] as? String ?? "") + value
            delta(type + "_delta", type, value)
        }

        private mutating func call(_ index: Int, id: String?, name: String?, args: String?, complete: Bool = false) {
            var tool = calls[index] ?? Call()
            if let id, !id.isEmpty { tool.id = id }
            if let name, !name.isEmpty { tool.name = name }
            let part = complete && !tool.arguments.isEmpty ? "" : (args ?? "")
            tool.arguments += part
            if !tool.sent && currentCall == nil && !tool.id.isEmpty && !tool.name.isEmpty {
                open("tool_use", ["id": tool.id, "name": tool.name, "input": Object()])
                currentCall = index
                tool.sent = true
                delta("input_json_delta", "partial_json", tool.arguments)
            } else if currentCall == index {
                delta("input_json_delta", "partial_json", part)
            }
            calls[index] = tool
        }

        private mutating func readUsage(_ value: Any?) {
            guard let usage = value as? Object else { return }
            input = usage["input_tokens"] as? Int ?? usage["prompt_tokens"] as? Int ?? input
            output = usage["output_tokens"] as? Int ?? usage["completion_tokens"] as? Int ?? output
        }

        mutating func consume(_ event: Object, format: DeepSeekWireFormat) throws {
            guard !(event["error"] is Object) else { throw Failure(502, "Provider error") }
            readUsage(event["usage"])
            if format == .openaiChat {
                guard let choice = (event["choices"] as? [Object])?.first else { return }
                if let reason = choice["finish_reason"] as? String {
                    if reason == "content_filter" { throw Failure(400, "content_filter") }
                    limit = reason == "length"
                    finished = true
                }
                let message = choice["delta"] as? Object ?? choice["message"] as? Object ?? [:]
                append(message["reasoning_content"] as? String ?? message["reasoning"] as? String, thinking: true)
                append(DeepSeekProtocolBridge.text(message["content"]))
                for (offset, item) in (message["tool_calls"] as? [Object] ?? []).enumerated() {
                    let f = item["function"] as? Object
                    call(item["index"] as? Int ?? offset, id: item["id"] as? String,
                         name: f?["name"] as? String, args: f?["arguments"] as? String)
                }
                return
            }
            let index = event["output_index"] as? Int ?? 0
            let change = event["delta"] as? String
            switch event["type"] as? String {
            case "response.output_text.delta", "response.refusal.delta":
                append(change)
                receivedParts.insert("text\(index)")
            case "response.reasoning_summary_text.delta", "response.reasoning_text.delta", "response.reasoning.delta":
                append(change, thinking: true)
                receivedParts.insert("reasoning\(index)")
            case "response.output_text.done", "response.reasoning_summary_text.done", "response.reasoning_text.done":
                let thinking = event["type"] as? String != "response.output_text.done"
                let key = (thinking ? "reasoning" : "text") + String(index)
                if let text = event["text"] as? String, receivedParts.insert(key).inserted {
                    append(text, thinking: thinking)
                }
            case "response.function_call_arguments.delta":
                call(index, id: event["call_id"] as? String, name: event["name"] as? String, args: change)
            case "response.function_call_arguments.done":
                call(index, id: event["call_id"] as? String, name: event["name"] as? String,
                     args: event["arguments"] as? String, complete: true)
            case "response.output_item.added", "response.output_item.done":
                if let item = event["item"] as? Object { consumeItem(item, index: index) }
            case "response.failed", "error": throw Failure(502, "Provider error")
            case "response.completed", "response.incomplete", nil, "response":
                let response = event["response"] as? Object ?? event
                if response["status"] as? String == "failed" { throw Failure() }
                limit = response["status"] as? String == "incomplete" || event["type"] as? String == "response.incomplete"
                readUsage(response["usage"])
                for (offset, item) in (response["output"] as? [Object] ?? []).enumerated() {
                    consumeItem(item, index: offset)
                }
                finished = true
            default: break
            }
        }

        private mutating func consumeItem(_ item: Object, index: Int) {
            switch item["type"] as? String {
            case "function_call":
                call(index, id: item["call_id"] as? String ?? item["id"] as? String, name: item["name"] as? String,
                     args: item["arguments"] as? String, complete: true)
            case "reasoning", "message":
                let thinking = item["type"] as? String == "reasoning"
                let key = (thinking ? "reasoning" : "text") + String(index)
                let value = DeepSeekProtocolBridge.text(item[thinking ? "summary" : "content"])
                if !value.isEmpty && receivedParts.insert(key).inserted { append(value, thinking: thinking) }
            default: break
            }
        }

        mutating func finish() throws {
            closeBlock()
            for index in calls.keys.sorted() {
                guard let tool = calls[index], !tool.name.isEmpty, !tool.id.isEmpty else { throw Failure() }
                if !tool.sent {
                    call(index, id: nil, name: nil, args: nil)
                    closeBlock()
                }
                let args = tool.arguments.isEmpty ? "{}" : tool.arguments
                guard let value = try? JSONSerialization.jsonObject(with: Data(args.utf8)) as? Object,
                      let position = blocks.firstIndex(where: { $0["id"] as? String == tool.id })
                else { throw Failure(502, "Invalid tool arguments") }
                blocks[position]["input"] = value
            }
            guard !blocks.isEmpty else { throw Failure() }
            pending.append(["type": "message_delta", "delta": ["stop_reason": reason, "stop_sequence": NSNull()] as Object,
                            "usage": usage])
            pending.append(["type": "message_stop"])
        }
    }
}
