//  SentenceEmbedder.swift
//  Turns a phrase into a 384-number vector on the phone, so a product can be found by what it is
//  for ("my dog is hungry" finds dog food) and not only by the words in its name. The model is
//  all-MiniLM-L6-v2 (Apache-2.0) converted to Core ML: no network, no account, works offline.
//  Nearby meanings get nearby vectors; Couchbase Lite's vector index finds the nearest products.

import Foundation
import CoreML

final class SentenceEmbedder: @unchecked Sendable {
    static let dimensions = 384
    /// The model takes a fixed 48 tokens: longer text is cut, shorter is padded.
    private static let length = 48

    private let model: MLModel
    private let vocab: [String: Int32]
    private let lock = NSLock()

    /// Nil when the model or its vocabulary is missing from the app bundle.
    init?() {
        guard let modelURL = Bundle.main.url(forResource: "MiniLM", withExtension: "mlmodelc"),
              let vocabURL = Bundle.main.url(forResource: "MiniLM-vocab", withExtension: "txt"),
              let text = try? String(contentsOf: vocabURL, encoding: .utf8) else { return nil }
        let config = MLModelConfiguration()
        #if targetEnvironment(simulator)
        config.computeUnits = .cpuOnly   // the Simulator has no Neural Engine
        #else
        config.computeUnits = .all
        #endif
        let m: MLModel
        do { m = try MLModel(contentsOf: modelURL, configuration: config) }
        catch { NSLog("[Meaning] model failed to load: %@", "\(error)"); return nil }
        model = m
        var v: [String: Int32] = [:]
        for (i, token) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            v[String(token)] = Int32(i)
        }
        vocab = v
    }

    /// The unit-length vector for `text`, or nil if the model fails.
    func embed(_ text: String) -> [Float]? {
        let ids = tokenize(text)
        guard let inputIDs = try? MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32),
              let mask = try? MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32) else { return nil }
        for i in 0..<Self.length {
            inputIDs[i] = NSNumber(value: i < ids.count ? ids[i] : 0)
            mask[i] = NSNumber(value: i < ids.count ? 1 : 0)
        }
        let input = try? MLDictionaryFeatureProvider(dictionary: ["input_ids": inputIDs, "attention_mask": mask])
        lock.lock(); defer { lock.unlock() }
        guard let input, let out = try? model.prediction(from: input),
              let e = out.featureValue(for: "embedding")?.multiArrayValue else { return nil }
        return Self.floats(e)
    }

    /// The output as Float, read by its real element type (the model computes in half precision).
    private static func floats(_ e: MLMultiArray) -> [Float] {
        let n = min(e.count, dimensions)
        switch e.dataType {
        case .float16:
            return e.withUnsafeBufferPointer(ofType: Float16.self) { Array($0.prefix(n)).map(Float.init) }
        case .float32:
            return e.withUnsafeBufferPointer(ofType: Float.self) { Array($0.prefix(n)) }
        case .double:
            return e.withUnsafeBufferPointer(ofType: Double.self) { Array($0.prefix(n)).map(Float.init) }
        default:
            return (0..<n).map { e[$0].floatValue }
        }
    }

    // MARK: - BERT uncased WordPiece, as the model was trained

    private func tokenize(_ text: String) -> [Int32] {
        let cls = vocab["[CLS]"] ?? 101, sep = vocab["[SEP]"] ?? 102, unk = vocab["[UNK]"] ?? 100
        var ids: [Int32] = [cls]
        for word in basicTokens(text) {
            ids += wordPiece(word, unk: unk)
            if ids.count >= Self.length - 1 { break }
        }
        ids = Array(ids.prefix(Self.length - 1))
        ids.append(sep)
        return ids
    }

    /// Lowercase, strip accents, split on whitespace and punctuation (each mark its own token).
    private func basicTokens(_ text: String) -> [String] {
        let folded = text.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        var out: [String] = [], current = ""
        for ch in folded {
            if ch.isWhitespace {
                if !current.isEmpty { out.append(current); current = "" }
            } else if ch.isPunctuation || ch.isSymbol {
                if !current.isEmpty { out.append(current); current = "" }
                out.append(String(ch))
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// Longest match first; pieces after the first carry "##".
    private func wordPiece(_ word: String, unk: Int32) -> [Int32] {
        let chars = Array(word)
        if chars.count > 100 { return [unk] }
        var pieces: [Int32] = [], start = 0
        while start < chars.count {
            var end = chars.count, found: Int32?
            while start < end {
                let sub = (start > 0 ? "##" : "") + String(chars[start..<end])
                if let id = vocab[sub] { found = id; break }
                end -= 1
            }
            guard let id = found else { return [unk] }
            pieces.append(id)
            start = end
        }
        return pieces
    }
}
