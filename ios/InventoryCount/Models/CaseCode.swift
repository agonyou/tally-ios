//  CaseCode.swift
//  Shipping-case barcodes: ITF-14 on corrugated cartons and GS1-128 on case labels. Both carry a
//  14-digit GTIN for the case; a GS1-128 label can also name the GTIN of what is inside (AI 02)
//  and how many units (AI 37). The case's product is found through the item GTIN inside it: drop
//  the packaging indicator (the first digit) and recompute the check digit, the usual GS1 way of
//  numbering a case after its item.

import Foundation
import Vision

enum CaseCode {
    struct Parsed: Equatable {
        var gtin14: String     // the case, or (AI 02) the contents
        var units: Int?        // AI 37: units in the case
    }

    /// A barcode the scanner or a photo read. Item codes and QR codes keep their old kinds; ITF-14
    /// and GS1-128 become `.carton` with the 14-digit GTIN as the value. Anything else is dropped.
    static func scanned(symbology: VNBarcodeSymbology, payload v: String) -> ScannedCode? {
        switch symbology {
        case .qr: return ScannedCode(type: .qr, value: v)
        case .upce: return ScannedCode(type: .upc, value: v)
        case .ean13, .ean8: return ScannedCode(type: v.count == 12 ? .upc : .ean, value: v)
        case .itf14:
            guard isGTIN14(v) else { return nil }
            return ScannedCode(type: .carton, value: v)
        case .code128:
            guard let p = parseGS1(v) else { return nil }
            return ScannedCode(type: .carton, value: p.gtin14, units: p.units)
        default: return nil
        }
    }

    /// The item GTIN-13 inside a case GTIN-14. Indicator 0 is the item itself; 9 is a
    /// variable-measure trade item, which has no fixed item GTIN.
    static func itemGTIN13(fromCase gtin14: String) -> String? {
        guard isGTIN14(gtin14), let indicator = gtin14.first, indicator != "9" else { return nil }
        if indicator == "0" { return String(gtin14.dropFirst()) }
        let body = String(gtin14.dropFirst().prefix(12))
        return body + GTIN.checkDigit(body)
    }

    /// 14 digits with a valid GS1 check digit.
    static func isGTIN14(_ v: String) -> Bool {
        v.count == 14 && v.allSatisfy(\.isASCIIDigit) && GTIN.checkDigit(String(v.prefix(13))) == String(v.last!)
    }

    /// A GS1 element string, as scanners deliver it: optional symbology prefix (]C1), FNC1 as a
    /// group separator (GS, U+001D), or the human-readable form with the AIs in parentheses.
    /// Returns the GTIN (AI 02 before AI 01) and AI 37, or nil when there is no valid GTIN.
    static func parseGS1(_ raw: String) -> Parsed? {
        var s = raw
        for prefix in ["]C1", "]e0", "]d2", "]Q3"] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
        let gs: Character = "\u{1D}"
        if s.contains("(") {
            // "(01)10012345678902(37)24" → GS-separated, so every field can end the same way.
            s = s.replacingOccurrences(of: "(", with: String(gs)).replacingOccurrences(of: ")", with: "")
        }
        var fields: [String: String] = [:]
        var rest = Substring(s)
        while !rest.isEmpty {
            if rest.first == gs { rest.removeFirst(); continue }
            guard rest.count >= 2 else { break }
            let ai2 = String(rest.prefix(2))
            if let n = fixed[ai2] {
                guard rest.count >= 2 + n else { break }
                fields[ai2] = String(rest.dropFirst(2).prefix(n))
                rest = rest.dropFirst(2 + n)
            } else if variable.contains(ai2) {
                let body = rest.dropFirst(2)
                let end = body.firstIndex(of: gs) ?? body.endIndex
                fields[ai2] = String(body[body.startIndex..<end])
                rest = body[end...]
            } else {
                break   // an AI this reader does not know: keep what was read so far
            }
        }
        guard let gtin = [fields["02"], fields["01"]].compactMap({ $0 }).first(where: isGTIN14) else { return nil }
        let units = fields["37"].flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }
        return Parsed(gtin14: gtin, units: units)
    }

    // Two-digit AIs with a fixed length (digits after the AI), and the variable-length ones a case
    // label commonly carries. Four-digit AIs (weights, measures) are not read.
    private static let fixed: [String: Int] = ["00": 18, "01": 14, "02": 14, "11": 6, "12": 6, "13": 6,
                                               "15": 6, "16": 6, "17": 6, "20": 2]
    private static let variable: Set<String> = ["10", "21", "22", "30", "37", "90", "91", "92", "93",
                                                "94", "95", "96", "97", "98", "99"]
}
