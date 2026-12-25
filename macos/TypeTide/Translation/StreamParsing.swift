import Foundation

struct StreamingLineAssembler {
    private var buffer = Data()
    private var checkedBOM = false

    mutating func feed(_ data: Data) -> [String] {
        var incoming = data
        if !checkedBOM {
            checkedBOM = true
            if incoming.starts(with: [0xEF, 0xBB, 0xBF]) { incoming.removeFirst(3) }
        }
        buffer.append(incoming)
        var lines: [String] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            var lineData = buffer[..<newline]
            buffer.removeSubrange(...newline)
            if lineData.last == 0x0D { lineData = lineData.dropLast() }
            if !lineData.isEmpty, let line = String(data: lineData, encoding: .utf8) { lines.append(line) }
        }
        return lines
    }

    mutating func finish() -> [String] {
        defer { buffer.removeAll(keepingCapacity: false) }
        if buffer.last == 0x0D { buffer.removeLast() }
        guard !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) else { return [] }
        return [line]
    }
}

enum OpenAISSEDecoder {
    struct Chunk {
        var content: String?
        var finishReason: String?
        /// Some servers report a failure inside a stream that began with HTTP 200.
        var error: String?
        var isDone = false
        var usage: TokenUsage?
    }

    static func content(from line: String) -> String? { chunk(from: line)?.content }

    static func chunk(from line: String) -> Chunk? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        if payload == "[DONE]" { return Chunk(isDone: true) }
        guard let data = payload.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let error = json["error"], !(error is NSNull) {
            return Chunk(error: providerError(from: payload) ?? tr("The server reported an error."))
        }
        let choice = (json["choices"] as? [[String: Any]])?.first
        let content = (choice?["delta"] as? [String: Any])?["content"] as? String
        return Chunk(content: content?.isEmpty == false ? content : nil, finishReason: choice?["finish_reason"] as? String,
                     usage: TokenUsage(openAI: json["usage"]))
    }
}
