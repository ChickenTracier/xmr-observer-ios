import Foundation
import CoreFoundation

struct RaffleRecord: Codable, Equatable, Sendable {
    struct Field: Codable, Equatable, Sendable {
        let label: String
        let value: String
    }
    let group: String?
    let fields: [Field]
}

struct RaffleRecords: Codable, Equatable, Sendable {
    let items: [RaffleRecord]
    let truncated: Bool

    private static let limit = 300

    static func parse(_ body: String) throws -> Self {
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.hasPrefix("<"), !text.uppercased().hasPrefix("ERROR:") else {
            throw ProviderError.invalidPayload
        }
        guard !text.isEmpty else { return Self(items: [], truncated: false) }
        var records: [RaffleRecord] = []

        if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed) {
            append(object, group: nil, depth: 0, into: &records)
        } else {
            let lines = text.split(whereSeparator: \.isNewline).map(String.init)
            if text.hasPrefix("{") || text.hasPrefix("[") {
                // Accept newline-delimited JSON and timestamp-prefixed log lines.
                for line in lines.prefix(limit + 1) {
                    if let value = try? JSONSerialization.jsonObject(with: Data(line.utf8)) {
                        append(value, group: nil, depth: 0, into: &records)
                    } else if let date = datePrefix(line) {
                        records.append(log(line, date: date))
                    } else {
                        throw ProviderError.invalidPayload
                    }
                }
            } else if let table = delimited(lines) {
                records = table
            } else {
                records = lines.prefix(limit + 1).map { log($0, date: datePrefix($0)) }
            }
        }
        return Self(items: Array(records.prefix(limit)), truncated: records.count > limit)
    }

    private static func append(_ value: Any, group: String?, depth: Int, into result: inout [RaffleRecord]) {
        guard depth < 7, result.count <= limit else { return }
        if let array = value as? [Any] {
            for item in array.prefix(limit + 1) { append(item, group: group, depth: depth + 1, into: &result) }
        } else if let object = value as? [String: Any] {
            let keys = object.keys.sorted()
            let fields = keys.compactMap { key in scalar(object[key]).map {
                RaffleRecord.Field(label: label(key), value: $0)
            } }
            if !fields.isEmpty { result.append(RaffleRecord(group: group, fields: Array(fields.prefix(24)))) }
            for key in keys {
                guard let child = object[key], scalar(child) == nil else { continue }
                append(child, group: label(key), depth: depth + 1, into: &result)
            }
        } else if let scalar = scalar(value) {
            result.append(RaffleRecord(group: group, fields: [.init(label: "", value: scalar)]))
        }
    }

    private static func scalar(_ value: Any?) -> String? {
        if let text = value as? String { return String(text.prefix(1000)) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            return number.stringValue
        }
        return nil
    }

    private static func label(_ key: String) -> String {
        let spaced = key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        return String(spaced.prefix(80))
    }

    private static func datePrefix(_ line: String) -> Range<String.Index>? {
        line.range(of: #"^\[?\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2}(?::\d{2})?(?:\.\d+)?(?:Z|[+-]\d{2}:?\d{2})?\]?"#, options: .regularExpression)
    }

    private static func log(_ line: String, date: Range<String.Index>?) -> RaffleRecord {
        guard let date else { return RaffleRecord(group: nil, fields: [.init(label: "", value: String(line.prefix(1000)))]) }
        let title = line[date].trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let message = line[date.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return RaffleRecord(group: title, fields: message.isEmpty ? [] : [.init(label: "", value: String(message.prefix(1000)))])
    }

    private static func delimited(_ lines: [String]) -> [RaffleRecord]? {
        guard let header = lines.first, lines.count > 1 else { return nil }
        for separator: Character in ["\t", "|", ","] {
            let keys = columns(header, separator)
            guard keys.count > 1, keys.count <= 24,
                  keys.allSatisfy({ $0.range(of: #"^[A-Za-z][A-Za-z0-9 _/-]*$"#, options: .regularExpression) != nil })
            else { continue }
            let rows = lines.dropFirst().prefix(limit + 1).map { columns($0, separator) }
            guard rows.allSatisfy({ $0.count == keys.count }) else { continue }
            return rows.map { row in
                RaffleRecord(group: nil, fields: zip(keys, row).map { .init(label: label($0), value: String($1.prefix(1000))) })
            }
        }
        return nil
    }

    private static func columns(_ line: String, _ separator: Character) -> [String] {
        var values: [String] = []
        var field = ""
        var quoted = false
        var iterator = line.makeIterator()
        while let character = iterator.next() {
            if character == "\"" {
                if quoted {
                    if let next = iterator.next() {
                        if next == "\"" { field += "\"" }
                        else {
                            quoted = false
                            if next == separator {
                                values.append(field.trimmingCharacters(in: .whitespaces))
                                field = ""
                            } else { field.append(next) }
                        }
                    }
                } else { quoted = true }
            } else if character == separator && !quoted {
                values.append(field.trimmingCharacters(in: .whitespaces))
                field = ""
            } else { field.append(character) }
        }
        values.append(field.trimmingCharacters(in: .whitespaces))
        return values
    }
}
