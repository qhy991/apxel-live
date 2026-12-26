import Foundation

/// One reviewed arithmetic expression. Only the caller may dispatch its buttons.
struct Calculation {
    let expression: String
    let answer: String
    var keys: [String] { expression.filter { !$0.isWhitespace }.map(String.init) + ["="] }

    init?(_ text: String) {
        guard text.count <= 128 else { return nil }
        let request = text.folding(options: .widthInsensitive, locale: nil)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = request.wholeMatch(of: #/
            (?:请|麻烦)?(?:帮我|给我|替我)?
            (?:(?:打开|启动|用|使用|在)计算器(?:里|中)?\h*,?\h*(?:然后|再)?(?:请)?(?:帮我|给我|替我)?)?
            (?:(?:算一算|算算|算一下|算下|计算一下|计算|算)\h*[:,]?)?\h*
            ([0-9]{1,4}|[零〇一二两三四五六七八九十百千]{1,7})\h*
            (加上?|减去?|乘以?|除以|[+*×÷xX\/−-])\h*
            ([0-9]{1,4}|[零〇一二两三四五六七八九十百千]{1,7})
            \h*(?:等于多少|是多少|得多少|=|,?\h*(?:再|然后)?(?:把结果告诉我|告诉我结果|读出结果))?[。.!?]?
            /#),
            let left = Self.operand(match.1), let right = Self.operand(match.3) else { return nil }
        let op: String
        let value: Decimal
        switch match.2 {
        case "+", "加", "加上": op = "+"; value = Decimal(left + right)
        case "-", "−", "减", "减去": op = "−"; value = Decimal(left - right)
        case "*", "×", "x", "X", "乘", "乘以": op = "×"; value = Decimal(left * right)
        case "/", "÷", "除以":
            guard right != 0 else { return nil }
            op = "÷"
            value = Decimal(left) / Decimal(right)
        default: return nil
        }
        expression = "\(left) \(op) \(right)"
        answer = NSDecimalNumber(decimal: value).stringValue
    }

    private static func operand(_ text: Substring) -> Int? {
        if let digits = Int(text) { return digits }
        let normalized = text.replacingOccurrences(of: "〇", with: "零")
            .replacingOccurrences(of: "两", with: "二")
        let digits = normalized.compactMap(\.wholeNumberValue)
        if digits.count == normalized.count, digits.count <= 4, digits.allSatisfy({ $0 < 10 }) {
            return digits.reduce(0) { $0 * 10 + $1 }
        }
        // Spell out the parsed value to reject ambiguous or partially parsed Chinese numerals.
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .spellOut
        guard let value = formatter.number(from: normalized), (0...9999).contains(value.intValue),
              let spelling = formatter.string(from: value)?.replacingOccurrences(of: "〇", with: "零"),
              spelling == normalized || spelling.replacingOccurrences(of: "零一十", with: "零十") == normalized
        else { return nil }
        return value.intValue
    }

    private static let keyNames: [String: [String]] = [
        "0": ["zero", "零"], "1": ["one", "一"], "2": ["two", "二"], "3": ["three", "三"],
        "4": ["four", "四"], "5": ["five", "五"], "6": ["six", "六"], "7": ["seven", "七"],
        "8": ["eight", "八"], "9": ["nine", "九"],
        "+": ["plus", "add", "加", "加上"],
        "−": ["-", "minus", "subtract", "减", "减去"],
        "×": ["*", "x", "multiply", "times", "乘", "乘以"],
        "÷": ["/", "divide", "除", "除以"],
        "=": ["equals", "equal", "等于", "等号"]
    ]

    func matches(_ item: DeskItem, key: String) -> Bool {
        guard let identifier = item.calculatorButtonIdentifier, keys.contains(key) else { return false }
        let recognized = [item.title, identifier].compactMap {
            let name = $0.trimmingCharacters(in: .whitespaces).lowercased()
            return Self.keyNames.first { key, aliases in key == name || aliases.contains(name) }?.key
        }
        return !recognized.isEmpty && recognized.allSatisfy { $0 == key }
    }

    private static func displayNumber(_ text: String) -> String? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "−", with: "-")
        guard raw.wholeMatch(of: #/-?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?/#) != nil,
              let value = Decimal(string: raw.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        return NSDecimalNumber(decimal: value).stringValue
    }

    @MainActor func verifiedResult(before: DeskSnapshot, after: DeskSnapshot) -> String? {
        let numbers = after.changedCalculatorValues(from: before).compactMap { old, new -> String? in
            guard let shown = Self.displayNumber(new), shown != Self.displayNumber(old) else { return nil }
            return shown
        }
        guard numbers.count == 1, numbers[0] == answer else { return nil }
        return numbers[0]
    }
}
