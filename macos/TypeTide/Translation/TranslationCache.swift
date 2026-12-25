//
//  TranslationCache.swift
//  TypeTide
//
//  简单 LRU 缓存，仅在内存中。
//

import CryptoKit
import Foundation

final class TranslationCache {
    static let shared = TranslationCache()

    private let capacity: Int
    private var store: [String: String] = [:]
    private var order: [String] = []
    private let lock = NSLock()

    init(capacity: Int = 200) {
        self.capacity = max(1, capacity)
    }

    /// Everything that can change the result. `backend` is the provider's `cacheIdentity`, which never holds
    /// an API key; `prompt` is nil for engines that don't use one.
    func key(backend: String, prompt: PromptTemplate?, from: Language?, to: Language,
             style: RewriteStyle, format: String, text: String) -> String {
        let promptHash = prompt.map { SHA256.hash(data: Data($0.instructions.utf8)).description } ?? "none"
        return [backend, promptHash, from?.rawValue ?? "auto", to.rawValue, style.rawValue, format, text]
            .joined(separator: "\u{1F}")
    }

    func value(for key: String) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let v = store[key] else { return nil }
        touch(key)
        return v
    }

    func set(_ value: String, for key: String) {
        lock.lock(); defer { lock.unlock() }
        store[key] = value
        touch(key)
        while order.count > capacity {
            let evict = order.removeFirst()
            store[evict] = nil
        }
    }

    private func touch(_ key: String) {
        if let idx = order.firstIndex(of: key) { order.remove(at: idx) }
        order.append(key)
    }
}
