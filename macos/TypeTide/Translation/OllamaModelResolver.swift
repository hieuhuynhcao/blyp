//
//  OllamaModelResolver.swift
//  TypeTide
//
//  已安装模型列表与推荐。
//

import Foundation

enum OllamaModelResolver {
    struct ModelRecommendation: Equatable {
        let model: String
        let maximumParameterBillions: Double
    }

    /// 列出已安装模型名。
    static func installedModels() async -> [String] {
        struct Tags: Decodable {
            struct Model: Decodable { let name: String }
            let models: [Model]
        }
        guard let url = URL(string: "\(AppSettings.ollamaHost):\(AppSettings.ollamaPort)/api/tags"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let tags = try? JSONDecoder().decode(Tags.self, from: data) else { return [] }
        return tags.models.map(\.name)
    }

    /// Pick the largest installed model that should fit comfortably in unified memory.
    /// Model tags without an explicit parameter count are ignored unless no sized model exists.
    static func recommendation(
        from models: [String],
        physicalMemoryBytes: UInt64 = ProcessInfo.processInfo.physicalMemory
    ) -> ModelRecommendation? {
        guard !models.isEmpty else { return nil }
        let gib = Double(physicalMemoryBytes) / 1_073_741_824
        let cap: Double = gib < 8 ? 3 : gib < 16 ? 7 : gib < 32 ? 14 : 32
        let sized = models.compactMap { model -> (String, Double)? in
            guard let size = parameterBillions(in: model) else { return nil }
            return (model, size)
        }
        let fitting = sized.filter { $0.1 <= cap }.max { $0.1 < $1.1 }
        let fallback = sized.min { $0.1 < $1.1 }
        guard let selected = fitting ?? fallback else {
            return ModelRecommendation(model: models[0], maximumParameterBillions: cap)
        }
        return ModelRecommendation(model: selected.0, maximumParameterBillions: cap)
    }

    private static func parameterBillions(in model: String) -> Double? {
        let pattern = #"(?i)(?:^|[:_-])(\d+(?:\.\d+)?)b(?:$|[:_-])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: model, range: NSRange(model.startIndex..., in: model)),
              let range = Range(match.range(at: 1), in: model) else { return nil }
        return Double(model[range])
    }
}
