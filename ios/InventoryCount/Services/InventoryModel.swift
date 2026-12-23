//  InventoryModel.swift
//  The parsing/summary model behind every capture mode: Apple Foundation Models on device.
//  Photos: Vision reads barcodes and printed text; the text model turns that and the notes into rows.
//  Cloud AI runs in Celios Nomad over the synced data, not on the phone.

import Foundation
import FoundationModels

struct ParsedRow: Identifiable, Hashable {
    var id = UUID()
    var itemName: String
    var count: Int
    var countIsEstimate: Bool
    var attributes: String
    var annotation: String
    var location: String
    var confidence: Int
}

struct ParseResult {
    var rows: [ParsedRow]
    var sceneDescription: String
    var modelName: String
    var items: [DetectedItem] = []     // item boxes (+ name/color/material) for the photo overlay
}

@Generable(description: "One row of an inventory sheet")
struct GeneratedRow {
    @Guide(description: "Short product or item name, e.g. 'blue storage bin'")
    var itemName: String
    @Guide(description: "Number of units; 0 if unknown")
    var count: Int
    @Guide(description: "true when the count is an estimate or was only partially visible")
    var countIsEstimate: Bool
    @Guide(description: "Size, shape and color in a few words")
    var attributes: String
    @Guide(description: "Details worth recording: condition, labels, packaging, 'three shelves of 30 bins'")
    var annotation: String
    @Guide(description: "Location as 'site / rack / shelf / bin', using the default location unless the input names another")
    var location: String
    @Guide(description: "Confidence 0 to 100 that this row is correct")
    var confidence: Int
}

@Generable(description: "Rows extracted from a counter's notes")
struct GeneratedRows {
    @Guide(description: "One or two sentences describing the scene if a photo was described; otherwise empty")
    var sceneDescription: String
    var rows: [GeneratedRow]
}

@Generable(description: "Inventory summary")
struct GeneratedSummary {
    @Guide(description: "Two short paragraphs: what was counted, then notable observations")
    var summary: String
}

enum ModelAvailability: Equatable {
    case ready, notReady, notEligible, intelligenceOff, unsupportedOS
    var label: String {
        switch self {
        case .ready: return "Ready"
        case .notReady: return "Downloading"
        case .notEligible: return "Device not eligible"
        case .intelligenceOff: return "Apple Intelligence off"
        case .unsupportedOS: return "Needs iOS 26"
        }
    }
}

struct ModelFailure: LocalizedError { let message: String; var errorDescription: String? { message } }

enum ModelError: LocalizedError {
    case onDeviceUnavailable(ModelAvailability)
    var errorDescription: String? {
        switch self {
        case .onDeviceUnavailable(let a): return "On-device model unavailable: \(a.label). Turn on Apple Intelligence in Settings."
        }
    }
}

@MainActor
final class InventoryModel: ObservableObject {
    static let shared = InventoryModel()

    @Published private(set) var availability: ModelAvailability = .unsupportedOS
    @Published var keepLoaded: Bool = UserDefaults.standard.bool(forKey: "tally.keepLoaded") {
        didSet { UserDefaults.standard.set(keepLoaded, forKey: "tally.keepLoaded"); if keepLoaded { prewarm() } }
    }

    private var parseSession: LanguageModelSession?
    private var summarySession: LanguageModelSession?
    let onDeviceModelName = "Apple on-device model"

    private init() { refreshAvailability() }

    func refreshAvailability() {
        #if targetEnvironment(simulator)
        availability = .ready
        #else
        switch SystemLanguageModel.default.availability {
        case .available: availability = .ready
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible: availability = .notEligible
            case .appleIntelligenceNotEnabled: availability = .intelligenceOff
            case .modelNotReady: availability = .notReady
            @unknown default: availability = .notReady
            }
        }
        if keepLoaded && availability == .ready { prewarm() }
        #endif
    }

    var usesOnDevice: Bool { availability == .ready }

    private func makeSession() -> LanguageModelSession {
        if let parseSession { return parseSession }
        let s = LanguageModelSession(instructions: """
            You turn a warehouse counter's notes into inventory sheet rows: one row per distinct kind \
            of item. Rules:
            - count is the TOTAL number of units of that item. When the notes give a structure \
              (e.g. "three shelves with thirty bins each"), multiply carefully: 3 × 30 = 90.
            - countIsEstimate is true ONLY when the counter says about/roughly/approximately, or says \
              they could not see everything. A plain number is NOT an estimate.
            - itemName: two to four words, singular ("blue storage bin").
            - attributes: size, shape, color only, a few words.
            - annotation: short facts the counter actually stated (condition, damage, packaging, \
              shelf layout), under 15 words. Leave it EMPTY when nothing was stated. Never copy \
              wording from these instructions.
            - location: the default location unless the note names another.
            - confidence: 90–100 when the note is explicit, lower when you inferred or guessed.
            Never invent items the counter did not mention.
            """)
        parseSession = s
        return s
    }

    private func makeSummarySession() -> LanguageModelSession {
        if let summarySession { return summarySession }
        let s = LanguageModelSession(instructions: "You summarize warehouse inventory counts for a manager in plain prose. Two short paragraphs, under 150 words, no headings.")
        summarySession = s
        return s
    }

    /// A session rejects overlapping requests; wait briefly for the previous one to finish.
    private func awaitIdle(_ s: LanguageModelSession) async {
        var tries = 0
        while s.isResponding && tries < 50 { try? await Task.sleep(for: .milliseconds(100)); tries += 1 }
    }

    /// Readable text for Foundation Models failures.
    static func describe(_ error: Error) -> String {
        if let g = error as? LanguageModelSession.GenerationError {
            switch g {
            case .exceededContextWindowSize: return "Too much text for the on-device model in one go. Summarize fewer rows."
            case .assetsUnavailable: return "The on-device model assets are not available yet. Check Apple Intelligence in Settings."
            case .guardrailViolation: return "The on-device model declined this content (guardrail)."
            case .unsupportedGuide: return "Internal: unsupported generation guide."
            case .unsupportedLanguageOrLocale: return "The on-device model does not support this language."
            case .decodingFailure: return "The on-device model returned something unreadable. Try again."
            case .rateLimited: return "The on-device model is busy. Try again in a moment."
            case .concurrentRequests: return "The on-device model is still working on the previous request."
            case .refusal: return "The on-device model refused this request."
            @unknown default: return "On-device model error: \(g.localizedDescription)"
            }
        }
        let text = error.localizedDescription
        if text.contains("GenerationError") {
            return "The on-device model could not run here. On the iOS Simulator this is a known runtime/host mismatch (the model itself works on this Mac); run on an iPhone with Apple Intelligence."
        }
        return text
    }

    func prewarm() {
        #if !targetEnvironment(simulator)
        guard availability == .ready else { return }
        makeSession().prewarm()
        makeSummarySession().prewarm()
        #endif
    }

    // MARK: - Parse

    func parse(text: String, photo: PhotoAnalysis? = nil,
               defaultLocation: ItemLocation, knownLocations: [String]) async throws -> ParseResult {
        let notes = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let codes = photo?.codes ?? []

        var prompt = contextBlock(notes: notes, photo: photo, codes: codes, defaultLocation: defaultLocation, knownLocations: knownLocations)
        if let photo {
            prompt += """


            This came from a PHOTO analyzed on device (you cannot see pixels — only the detections above).
            Rules for photos:
            - Each DETECTED ITEM is one physical container/product. Make ONE row per item, or one row per
              distinct label when several items share a label (then count = how many share it).
            - Use the item's given name verbatim as itemName (it is already cleaned); only fix an
              obvious OCR typo. Put its kind (if given) and color in attributes.
            - If one name clearly contains TWO product names, make two rows.
            - Signage/menu text is context only — never a row.
            - annotation stays empty unless the counter's notes say something about that item.
            - If no items were detected, make one row per whole-frame label line instead.
            - count = 1 per container unless the notes say otherwise. Do not invent items.
            - sceneDescription: one sentence from the scene tags and labels (e.g. "Display case of gelato pans").
            """
            _ = photo.sceneTags
        }
        if !notes.isEmpty { prompt += "\n\nCounter's notes:\n\(notes)" }

        #if !targetEnvironment(simulator)
        if usesOnDevice {
            let s = makeSession()
            await awaitIdle(s)
            do {
                let r: LanguageModelSession.Response<GeneratedRows> = try await s.respond(
                    to: prompt, generating: GeneratedRows.self,
                    options: GenerationOptions(samplingMode: .greedy)
                )
                return ParseResult(
                    rows: r.content.rows.map { ParsedRow(itemName: $0.itemName, count: max(0, $0.count), countIsEstimate: $0.countIsEstimate,
                                                         attributes: $0.attributes, annotation: $0.annotation,
                                                         location: $0.location.isEmpty ? defaultLocation.display : $0.location,
                                                         confidence: min(100, max(0, $0.confidence))) },
                    sceneDescription: r.content.sceneDescription, modelName: onDeviceModelName, items: photo?.items ?? [])
            } catch {
                parseSession = nil   // a failed session can be left unusable; start fresh next time
                throw ModelFailure(message: InventoryModel.describe(error))
            }
        }
        throw ModelError.onDeviceUnavailable(availability)
        #else
        // Simulator only: the on-device model does not run here, so use the rule-based parser.
        return fallbackParse(text: notes, photo: photo, defaultLocation: defaultLocation, knownLocations: knownLocations)
        #endif
    }

    /// Shared context: location, known locations, barcodes, and the structured photo detections.
    private func contextBlock(notes: String, photo: PhotoAnalysis?, codes: [ScannedCode],
                              defaultLocation: ItemLocation, knownLocations: [String]) -> String {
        var c = "Default location: \(defaultLocation.display)."
        if !knownLocations.isEmpty { c += " Known locations: \(knownLocations.joined(separator: "; "))." }
        if !codes.isEmpty { c += " Barcodes seen: " + codes.map { "\($0.type.rawValue.uppercased()) \($0.value)" }.joined(separator: ", ") + "." }
        guard let photo else { return c }
        if !photo.sceneTags.isEmpty { c += "\nScene tags (on-device classifier): \(photo.sceneTags.joined(separator: ", "))." }
        if !photo.items.isEmpty {
            c += "\nDETECTED ITEMS (\(photo.items.count), reading order top-left → bottom-right):"
            for (i, it) in photo.items.enumerated() {
                c += "\n  \(i + 1). \(it.summaryLine.isEmpty ? "container, no readable label" : it.summaryLine)"
            }
        }
        if !photo.signage.isEmpty { c += "\nSignage / menu text NOT on the item rail (context only, not items): " + photo.signage.joined(separator: " | ") }
        if photo.items.isEmpty, !photo.text.isEmpty { c += "\nWhole-frame label text (one line per label, may contain OCR errors):\n\(photo.text)" }
        return c
    }

    // MARK: - Summary

    /// For crews that are not a store; a store's end-of-shift summary comes from Nomad.
    func summarize(entries: [CountEntry]) async throws -> (text: String, model: String) {
        let items = entries.filter { $0.kind == .entry }
        // Precompute the arithmetic — the on-device model narrates, it does not add.
        let distinct = Set(items.map { $0.itemName.lowercased() }).count
        let units = items.reduce(0) { $0 + $1.count }
        let estimates = items.filter(\.countIsEstimate)
        let byLocation = Dictionary(grouping: items, by: { $0.location.display })
            .map { "\($0.key): \($0.value.reduce(0) { $0 + $1.count }) units in \($0.value.count) rows" }
            .sorted().joined(separator: "; ")
        let byItem = Dictionary(grouping: items, by: { $0.itemName })
            .map { "\($0.key): \($0.value.reduce(0) { $0 + $1.count })\($0.value.contains { $0.countIsEstimate } ? " (includes an estimate)" : "")" }
            .sorted().joined(separator: "; ")
        let notes = items.filter { !$0.annotation.isEmpty }.map { "\($0.itemName) — \($0.annotation)" }.joined(separator: "; ")
        let prompt = """
        Facts (already computed, use them exactly as given, do not recompute):
        - Distinct item types: \(distinct). Total units: \(units).
        - Totals per item: \(byItem).
        - Totals per location: \(byLocation).
        - Estimated counts: \(estimates.isEmpty ? "none" : estimates.map { "\($0.itemName) ≈\($0.count)" }.joined(separator: ", ")).
        - Rows flagged for review: \(items.filter(\.needsReview).count).
        - Counter's notes: \(notes.isEmpty ? "none" : notes).
        Write two short paragraphs for the manager: first what was counted, then notable observations (damage, estimates, anything to re-check). Under 120 words. Plain prose, no headings, no lists.
        """
        #if !targetEnvironment(simulator)
        if usesOnDevice {
            let s = makeSummarySession()
            await awaitIdle(s)
            do {
                let r = try await s.respond(to: prompt)
                return (r.content.trimmingCharacters(in: .whitespacesAndNewlines), onDeviceModelName)
            } catch {
                summarySession = nil   // a failed session can be left unusable; start fresh next time
                throw ModelFailure(message: InventoryModel.describe(error))
            }
        }
        throw ModelError.onDeviceUnavailable(availability)
        #else
        // Simulator only: the on-device model does not run here, so use the rule-based summary.
        return fallbackSummary(entries: entries)
        #endif
    }

    // MARK: - Deterministic Fallbacks (for Simulator / Offline / Missing Model Assets)

    private static let wordToNumber: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
        "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90, "hundred": 100, "thousand": 1000
    ]

    private func normalizeNumberWord(_ word: String) -> String {
        if let n = Int(word) { return String(n) }
        if let n = InventoryModel.wordToNumber[word.lowercased()] { return String(n) }
        return word.uppercased()
    }

    private func extractCountAndClean(from input: String) -> (Int, String) {
        if let digitRange = input.range(of: #"\b\d+\b"#, options: .regularExpression),
           let count = Int(input[digitRange]) {
            var rest = input
            rest.removeSubrange(digitRange)
            return (count, rest)
        }

        let words = input.components(separatedBy: CharacterSet.whitespacesAndNewlines)
        var total = 0
        var currentChunk = 0
        var matchedIndices = Set<Int>()

        for (idx, w) in words.enumerated() {
            let clean = w.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters)
            if let val = InventoryModel.wordToNumber[clean] {
                matchedIndices.insert(idx)
                if val == 100 {
                    currentChunk = (currentChunk == 0 ? 1 : currentChunk) * 100
                } else if val == 1000 {
                    total += (currentChunk == 0 ? 1 : currentChunk) * 1000
                    currentChunk = 0
                } else {
                    currentChunk += val
                }
            }
        }
        total += currentChunk

        if total > 0 {
            let remainingWords = words.enumerated().filter { !matchedIndices.contains($0.offset) }.map(\.element)
            return (total, remainingWords.joined(separator: " "))
        }

        return (0, input)
    }

    private func parseTextNotes(text: String, defaultLocation: ItemLocation) -> [ParsedRow] {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return [] }

        var working = raw
        var loc = defaultLocation

        if let rackMatch = working.range(of: #"(?i)\brack\s+([A-Za-z0-9]+)\b"#, options: .regularExpression) {
            let matchStr = String(working[rackMatch])
            let rackVal = matchStr.components(separatedBy: .whitespaces).last?.uppercased() ?? ""
            if !rackVal.isEmpty { loc.rack = rackVal }
            working.removeSubrange(rackMatch)
        }
        if let shelfMatch = working.range(of: #"(?i)\bshelf\s+([A-Za-z0-9]+)\b"#, options: .regularExpression) {
            let matchStr = String(working[shelfMatch])
            let shelfWord = matchStr.components(separatedBy: .whitespaces).last?.lowercased() ?? ""
            let shelfVal = normalizeNumberWord(shelfWord)
            loc.shelf = "S\(shelfVal)"
            working.removeSubrange(shelfMatch)
        }
        if let binMatch = working.range(of: #"(?i)\bbin\s+([A-Za-z0-9]+)\b"#, options: .regularExpression) {
            let matchStr = String(working[binMatch])
            let binWord = matchStr.components(separatedBy: .whitespaces).last?.lowercased() ?? ""
            let binVal = normalizeNumberWord(binWord)
            loc.bin = "B\(binVal)"
            working.removeSubrange(binMatch)
        }

        var annotation = ""
        let conditionPattern = #"(?i)\b(?:(?:[0-9]+|one|two|three|four|five|several|some)?\s*(?:of them\s+)?)?(cracked|damaged|broken|dented|expired|open(?:ed)?|leaking|missing\s+label|dusty|cold|frozen)\b.*"#
        if let condRange = working.range(of: conditionPattern, options: .regularExpression) {
            annotation = String(working[condRange]).trimmingCharacters(in: CharacterSet(charactersIn: ",;.- \t"))
            working.removeSubrange(condRange)
        }

        var itemPhrases: [String] = []
        if working.contains("\n") {
            itemPhrases = working.components(separatedBy: "\n")
        } else if working.contains(";") {
            itemPhrases = working.components(separatedBy: ";")
        } else {
            let commaParts = working.components(separatedBy: ",")
            if commaParts.count > 1 && commaParts.allSatisfy({ part in
                let (_, rest) = extractCountAndClean(from: part)
                return rest != part
            }) {
                itemPhrases = commaParts
            } else {
                itemPhrases = [working]
            }
        }

        var rows: [ParsedRow] = []
        for phrase in itemPhrases {
            var itemWorking = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !itemWorking.isEmpty else { continue }

            var countIsEstimate = false
            let estPattern = #"(?i)\b(about|roughly|approx|approximately|around|estimated|estimate|nearly|≈|~)\b"#
            if let estRegex = try? NSRegularExpression(pattern: estPattern) {
                let range = NSRange(itemWorking.startIndex..., in: itemWorking)
                if estRegex.firstMatch(in: itemWorking, range: range) != nil {
                    countIsEstimate = true
                    itemWorking = estRegex.stringByReplacingMatches(in: itemWorking, range: range, withTemplate: "")
                }
            }

            var count = 0
            let multPattern = #"(?i)\b(\d+)\s*(?:shelves|boxes|cases|rows|pallets)?\s*(?:of|with|x|\*)\s*(\d+)\b"#
            if let multRegex = try? NSRegularExpression(pattern: multPattern),
               let match = multRegex.firstMatch(in: itemWorking, range: NSRange(itemWorking.startIndex..., in: itemWorking)),
               let r1 = Range(match.range(at: 1), in: itemWorking),
               let r2 = Range(match.range(at: 2), in: itemWorking),
               let full = Range(match.range, in: itemWorking),
               let n1 = Int(itemWorking[r1]), let n2 = Int(itemWorking[r2]) {
                count = n1 * n2
                itemWorking.removeSubrange(full)
            } else {
                let (extractedCount, cleanedWorking) = extractCountAndClean(from: itemWorking)
                count = extractedCount
                itemWorking = cleanedWorking
            }

            var attributes: [String] = []
            let colors = ["blue", "red", "green", "black", "white", "yellow", "orange", "brown", "purple", "grey", "gray", "clear"]
            for color in colors {
                if itemWorking.range(of: #"(?i)\b"# + color + #"\b"#, options: .regularExpression) != nil {
                    attributes.append(color.capitalized)
                }
            }

            var itemName = itemWorking
                .replacingOccurrences(of: #"(?i)\b(of|the|a|an|there are|we have|total)\b"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"[,\.\?!;]"#, with: " ", options: .regularExpression)
                .components(separatedBy: .whitespacesAndNewlines)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
                .capitalized

            if itemName.isEmpty { itemName = "Inventory Item" }
            if count <= 0 { count = 1 }

            rows.append(ParsedRow(
                itemName: itemName,
                count: count,
                countIsEstimate: countIsEstimate,
                attributes: attributes.joined(separator: ", "),
                annotation: annotation,
                location: loc.display,
                confidence: 90
            ))
        }

        return rows
    }

    private func fallbackParse(text: String, photo: PhotoAnalysis?,
                               defaultLocation: ItemLocation, knownLocations: [String]) -> ParseResult {
        if let photo, !photo.items.isEmpty {
            var grouped: [String: (count: Int, kind: String, color: String)] = [:]
            for item in photo.items {
                let rawName = !item.labelText.isEmpty ? item.labelText : (!item.name.isEmpty ? item.name : (item.tags.first ?? "Item"))
                let cleanName = rawName.trimmingCharacters(in: .whitespacesAndNewlines).capitalized
                let current = grouped[cleanName] ?? (count: 0, kind: item.kind, color: item.color)
                grouped[cleanName] = (count: current.count + max(1, item.count),
                                      kind: item.kind.isEmpty ? current.kind : item.kind,
                                      color: item.color.isEmpty ? current.color : item.color)
            }

            let rows = grouped.map { (name, info) in
                var attrs: [String] = []
                if !info.color.isEmpty { attrs.append(info.color.capitalized) }
                if !info.kind.isEmpty { attrs.append(info.kind.capitalized) }
                return ParsedRow(
                    itemName: name,
                    count: info.count,
                    countIsEstimate: false,
                    attributes: attrs.joined(separator: ", "),
                    annotation: text.isEmpty ? "" : text,
                    location: defaultLocation.display,
                    confidence: 90
                )
            }.sorted { $0.count > $1.count }

            let sceneDesc = photo.sceneTags.isEmpty ? "Display shelf with \(photo.items.count) detected items." : photo.sceneTags.joined(separator: ", ")
            return ParseResult(rows: rows, sceneDescription: sceneDesc, modelName: "Local Vision Parser (Simulator)", items: photo.items)
        }

        if let photo, (!photo.text.isEmpty || !photo.codes.isEmpty) {
            var rows: [ParsedRow] = []
            for code in photo.codes {
                rows.append(ParsedRow(
                    itemName: "Product \(code.value)",
                    count: 1,
                    countIsEstimate: false,
                    attributes: code.type.rawValue.uppercased(),
                    annotation: "",
                    location: defaultLocation.display,
                    confidence: 95
                ))
            }
            if rows.isEmpty {
                let lines = photo.text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                for line in lines.prefix(10) {
                    rows.append(ParsedRow(
                        itemName: line.trimmingCharacters(in: .whitespaces).capitalized,
                        count: 1,
                        countIsEstimate: false,
                        attributes: "",
                        annotation: "",
                        location: defaultLocation.display,
                        confidence: 85
                    ))
                }
            }
            return ParseResult(rows: rows, sceneDescription: photo.sceneTags.joined(separator: ", "), modelName: "OCR Parser (Simulator)", items: [])
        }

        let rows = parseTextNotes(text: text, defaultLocation: defaultLocation)
        return ParseResult(rows: rows, sceneDescription: "", modelName: "Rule-based Parser (Simulator)", items: [])
    }

    private func fallbackSummary(entries: [CountEntry]) -> (text: String, model: String) {
        let items = entries.filter { $0.kind == .entry }
        let distinct = Set(items.map { $0.itemName.lowercased() }).count
        let units = items.reduce(0) { $0 + $1.count }
        let estimates = items.filter(\.countIsEstimate)
        let reviewCount = items.filter(\.needsReview).count

        var firstPara = "Completed count of \(units) total units across \(distinct) distinct item types."
        let byLoc = Dictionary(grouping: items, by: { $0.location.display })
        if !byLoc.isEmpty {
            let locSummary = byLoc.map { "\($0.key) (\($0.value.reduce(0, { $0 + $1.count })) units)" }.sorted().joined(separator: ", ")
            firstPara += " Inventory was recorded across \(locSummary)."
        }

        var observations: [String] = []
        if !estimates.isEmpty {
            observations.append("\(estimates.count) line items are marked as estimated counts")
        }
        if reviewCount > 0 {
            observations.append("\(reviewCount) items flagged for manager review")
        }
        let notes = items.filter { !$0.annotation.isEmpty }.map { "\($0.itemName): \($0.annotation)" }
        if !notes.isEmpty {
            observations.append("Field notes: \(notes.prefix(3).joined(separator: "; "))")
        }

        let secondPara: String
        if observations.isEmpty {
            secondPara = "All items counted within expected parameters with no physical defects or discrepancies noted."
        } else {
            secondPara = "Notable observations: " + observations.joined(separator: ". ") + "."
        }

        let summary = "\(firstPara)\n\n\(secondPara)"
        return (summary, "Rule-based Summarizer (Simulator)")
    }
}
