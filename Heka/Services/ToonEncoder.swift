import Foundation

enum ToonEncoder {
    struct Failure: Error {}

    indirect enum Value {
        case null
        case bool(Bool)
        case number(String)
        case string(String)
        case array([Value])
        case object([Field])

        var isPrimitive: Bool {
            switch self {
            case .array, .object: false
            default: true
            }
        }

        var objectFields: [Field]? {
            guard case .object(let fields) = self, !fields.isEmpty else { return nil }
            return fields
        }

        func field(named key: String) -> Value? {
            guard case .object(let fields) = self else { return nil }
            return fields.first { $0.key == key }?.value
        }
    }

    struct Field {
        let key: String
        let value: Value
    }

    indirect enum Column {
        case leaf(String)
        case group(String, [Column])

        var header: String {
            switch self {
            case .leaf(let name): ToonEncoder.key(name)
            case .group(let name, let columns): ToonEncoder.key(name) + "{" + columns.map(\.header).joined(separator: ",") + "}"
            }
        }
    }

    static func encode(_ json: Data) throws -> String {
        let parsed = try JSONSerialization.jsonObject(with: json, options: [.fragmentsAllowed])
        return try rootLines(of: value(of: parsed)).joined(separator: "\n")
    }

    static func value(of parsed: Any) throws -> Value {
        switch parsed {
        case is NSNull: return .null
        case let string as String: return .string(string)
        case let array as [Any]: return .array(try array.map(value))
        case let object as [String: Any]:
            return .object(try object.sorted { precedes($0.key, $1.key) }.map { Field(key: $0.key, value: try value(of: $0.value)) })
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .bool(number.boolValue) }
            return .number(canonical(number))
        default: throw Failure()
        }
    }

    static func precedes(_ lhs: String, _ rhs: String) -> Bool {
        let priority = ["ok", "message", "id", "name"]
        switch (priority.firstIndex(of: lhs), priority.firstIndex(of: rhs)) {
        case (let left?, let right?): return left < right
        case (.some, nil): return true
        case (nil, .some): return false
        case (nil, nil): return lhs.unicodeScalars.lexicographicallyPrecedes(rhs.unicodeScalars)
        }
    }

    static func canonical(_ number: NSNumber) -> String {
        switch String(cString: number.objCType) {
        case "d", "f": return canonical(number.doubleValue)
        case "Q": return String(number.uint64Value)
        default: return String(number.int64Value)
        }
    }

    static func canonical(_ number: Double) -> String {
        guard number.isFinite else { return "null" }
        guard number != 0 else { return "0" }
        let sign = number < 0 ? "-" : ""
        let shortest = abs(number).description
        let parts = shortest.split(separator: "e", maxSplits: 1)
        let mantissa = parts[0].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        let integerPart = String(mantissa[0])
        let fractionPart = mantissa.count > 1 ? String(mantissa[1]) : ""
        var digits = Substring(integerPart + fractionPart)
        var pointPosition = integerPart.count + (parts.count > 1 ? Int(parts[1]) ?? 0 : 0)
        while digits.first == "0" { digits.removeFirst(); pointPosition -= 1 }
        while digits.last == "0" { digits.removeLast() }
        let exponent = pointPosition - 1
        if exponent >= -6 && exponent < 21 {
            if pointPosition <= 0 { return sign + "0." + String(repeating: "0", count: -pointPosition) + digits }
            if digits.count <= pointPosition { return sign + digits + String(repeating: "0", count: pointPosition - digits.count) }
            return sign + digits.prefix(pointPosition) + "." + digits.dropFirst(pointPosition)
        }
        let fraction = digits.dropFirst()
        return sign + digits.prefix(1) + (fraction.isEmpty ? "" : "." + fraction) + "e" + (exponent < 0 ? "-" : "+") + String(abs(exponent))
    }

    static func rootLines(of value: Value) -> [String] {
        switch value {
        case .array(let items): return arrayLines(key: nil, items, depth: 0)
        case .object(let fields):
            if let keyed = keyedLines(key: nil, fields, depth: 0) { return keyed }
            return fields.flatMap { fieldLines($0, depth: 0) }
        default: return [primitive(value, isRoot: true)]
        }
    }

    static func fieldLines(_ field: Field, depth: Int) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        let name = key(field.key)
        switch field.value {
        case .array(let items): return arrayLines(key: name, items, depth: depth)
        case .object(let fields):
            if let keyed = keyedLines(key: name, fields, depth: depth) { return keyed }
            return [indent + name + ":"] + fields.flatMap { fieldLines($0, depth: depth + 1) }
        default: return [indent + name + ": " + primitive(field.value)]
        }
    }

    static func arrayLines(key name: String?, _ items: [Value], depth: Int) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        let prefix = name ?? ""
        if items.isEmpty { return [indent + (name == nil ? "[]" : prefix + ": []")] }
        if items.allSatisfy(\.isPrimitive) { return [indent + prefix + "[\(items.count)]: " + items.map { primitive($0) }.joined(separator: ",")] }
        if let columns = uniformColumns(items) {
            return [indent + prefix + "[\(items.count)]{" + columns.map(\.header).joined(separator: ",") + "}:"]
                + items.map { String(repeating: "  ", count: depth + 1) + cells($0, columns).joined(separator: ",") }
        }
        return [indent + prefix + "[\(items.count)]:"] + items.flatMap { itemLines($0, depth: depth + 1) }
    }

    static func keyedLines(key name: String?, _ fields: [Field], depth: Int) -> [String]? {
        guard fields.count >= 2, let columns = uniformColumns(fields.map(\.value)) else { return nil }
        let indent = String(repeating: "  ", count: depth)
        let rowIndent = String(repeating: "  ", count: depth + 1)
        return [indent + (name ?? "") + "[\(fields.count):]{" + columns.map(\.header).joined(separator: ",") + "}:"]
            + fields.map { rowIndent + key($0.key) + ": " + cells($0.value, columns).joined(separator: ",") }
    }

    static func itemLines(_ item: Value, depth: Int) -> [String] {
        let indent = String(repeating: "  ", count: depth)
        switch item {
        case .array(let items):
            if items.isEmpty { return [indent + "- [0]:"] }
            if items.allSatisfy(\.isPrimitive) { return [indent + "- [\(items.count)]: " + items.map { primitive($0) }.joined(separator: ",")] }
            return [indent + "- [\(items.count)]:"] + items.flatMap { itemLines($0, depth: depth + 1) }
        case .object(let fields):
            guard let first = fields.first else { return [indent + "-"] }
            var lines = fieldLines(first, depth: depth + 1) + fields.dropFirst().flatMap { fieldLines($0, depth: depth + 1) }
            lines[0] = indent + "- " + lines[0].dropFirst(indent.count + 2)
            return lines
        default: return [indent + "- " + primitive(item)]
        }
    }

    static func uniformColumns(_ values: [Value]) -> [Column]? {
        guard let first = values.first?.objectFields else { return nil }
        let keys = Set(first.map(\.key))
        var columns: [Column] = []
        for name in first.map(\.key) {
            var column: [Value] = []
            for value in values {
                guard let fields = value.objectFields, fields.count == keys.count, let entry = value.field(named: name) else { return nil }
                column.append(entry)
            }
            if column.allSatisfy(\.isPrimitive) {
                columns.append(.leaf(name))
            } else if let nested = uniformColumns(column) {
                columns.append(.group(name, nested))
            } else {
                return nil
            }
        }
        return columns
    }

    static func cells(_ value: Value, _ columns: [Column]) -> [String] {
        columns.flatMap { column -> [String] in
            switch column {
            case .leaf(let name): value.field(named: name).map { [primitive($0)] } ?? []
            case .group(let name, let nested): value.field(named: name).map { cells($0, nested) } ?? []
            }
        }
    }

    static func primitive(_ value: Value, isRoot: Bool = false) -> String {
        switch value {
        case .null: "null"
        case .bool(let flag): flag ? "true" : "false"
        case .number(let text): text
        case .string(let text): needsQuotes(text, isRoot: isRoot) ? quoted(text) : text
        default: "null"
        }
    }

    static func needsQuotes(_ text: String, isRoot: Bool) -> Bool {
        guard let first = text.unicodeScalars.first, let last = text.unicodeScalars.last else { return true }
        if first == " " || first == "\t" || last == " " || last == "\t" { return true }
        if first == "-" || first == "#" || (isRoot && first == "\u{FEFF}") { return true }
        if ["true", "false", "null"].contains(text) { return true }
        if text.unicodeScalars.contains(where: { $0.value < 0x20 || ":\"\\[]{},".unicodeScalars.contains($0) }) { return true }
        return text.range(of: "^[+-]?[0-9]+(\\.[0-9]+)?(e[+-]?[0-9]+)?$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func key(_ name: String) -> String {
        guard let first = name.unicodeScalars.first, isKeyStart(first), name.unicodeScalars.allSatisfy({ isKeyStart($0) || ("0"..."9").contains($0) || $0 == "." }) else {
            return quoted(name)
        }
        return name
    }

    static func isKeyStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || scalar == "_"
    }

    static func quoted(_ text: String) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    result.unicodeScalars.append(scalar)
                }
            }
        }
        return result + "\""
    }
}
