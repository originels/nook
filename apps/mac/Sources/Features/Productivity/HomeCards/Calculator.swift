import SwiftUI

// MARK: - Calculator
// A basic calculator for the home of the notch, in the style of Apple's: × and ÷ go before + and −.

struct Calculator: Equatable {
    enum Operator: String, CaseIterable {
        case add = "+", subtract = "−", multiply = "×", divide = "÷"
        var goesFirst: Bool { self == .multiply || self == .divide }

        func apply(_ a: Decimal, _ b: Decimal) -> Decimal? {
            switch self {
            case .add:      return a + b
            case .subtract: return a - b
            case .multiply: return a * b
            case .divide:   return b == 0 ? nil : a / b
            }
        }
    }
    enum Key: Hashable {
        case digit(Int), comma, percent, sign, clear, delete, equals, op(Operator)
    }

    /// What is being typed ("12.5"), empty right after an operator.
    private(set) var entry = ""
    private var done: [(value: Decimal, op: Operator)] = []
    private var result: Decimal?
    private(set) var failed = false
    /// For a second "=": the last operation again.
    private var last: (op: Operator, value: Decimal)?

    static func == (a: Self, b: Self) -> Bool { a.display == b.display && a.line == b.line }

    /// The operator waiting for its second number (its key is lit).
    var pending: Operator? { entry.isEmpty && result == nil ? done.last?.op : nil }
    var isClear: Bool { entry.isEmpty && done.isEmpty && result == nil && !failed }

    var display: String {
        if failed { return tr("Erreur") }
        if !entry.isEmpty { return Self.show(typed: entry) }
        return Self.show(result ?? done.last?.value ?? 0)
    }
    /// The operation so far, above the number.
    var line: String { done.map { "\(Self.show($0.value)) \($0.op.rawValue)" }.joined(separator: " ") }

    mutating func press(_ key: Key) {
        if failed { self = Calculator() }
        switch key {
        case .digit(let digit):
            if result != nil { result = nil }
            guard entry.filter(\.isNumber).count < 15 else { return }
            entry = entry == "0" ? "\(digit)" : entry == "-0" ? "-\(digit)" : entry + "\(digit)"
        case .comma:
            if result != nil { result = nil }
            if entry.isEmpty { entry = "0" }
            if !entry.contains(".") { entry += "." }
        case .delete:
            if !entry.isEmpty { entry.removeLast(); if entry == "-" { entry = "" } } else { result = nil }
        case .clear:
            // First the number being typed, then everything, as on the Mac.
            if !entry.isEmpty, !done.isEmpty { entry = "" } else { self = Calculator() }
        case .sign:
            if entry.isEmpty, let value = result { result = -value; return }
            if entry.isEmpty { entry = "0" }
            entry = entry.hasPrefix("-") ? String(entry.dropFirst()) : "-" + entry
        case .percent:
            guard let value = current else { return }
            // "200 + 10 %": ten percent of 200.
            let of = done.last.map { $0.op.goesFirst ? 1 : $0.value } ?? 1
            set(value / 100 * of)
        case .op(let op):
            if let value = current {
                push(value, op)
            } else if !done.isEmpty {
                done[done.count - 1].op = op
            } else {
                push(0, op)
            }
        case .equals:
            if done.isEmpty {
                guard let last, let value = current, let next = last.op.apply(value, last.value) else { return }
                return set(next)
            }
            let value = current ?? done[done.count - 1].value
            last = (done[done.count - 1].op, value)
            var total: Decimal? = value
            while let (left, op) = done.popLast() { total = total.flatMap { op.apply(left, $0) } }
            if let total, !total.isNaN { set(total) } else { failed = true }
        }
    }

    private var current: Decimal? { entry.isEmpty ? result : Decimal(string: entry, locale: Locale(identifier: "en_US_POSIX")) }

    private mutating func set(_ value: Decimal) {
        (entry, result) = ("", value)
    }

    /// What can be worked out already is: a × or ÷ waiting, then everything before a + or −.
    private mutating func push(_ value: Decimal, _ op: Operator) {
        var value = value
        while let before = done.last, before.op.goesFirst || !op.goesFirst {
            guard let next = before.op.apply(before.value, value) else { failed = true; return }
            value = next
            done.removeLast()
        }
        (entry, result) = ("", nil)
        done.append((value, op))
    }

    // MARK: Numbers as text

    private static let format: NumberFormatter = {
        let format = NumberFormatter()
        format.numberStyle = .decimal
        format.maximumFractionDigits = 9
        return format
    }()

    private static func show(_ value: Decimal) -> String {
        if abs(value) >= 1_000_000_000_000_000 || (value != 0 && abs(value) < Decimal(string: "0.000000001")!) {
            return String(format: "%.6g", NSDecimalNumber(decimal: value).doubleValue)
        }
        return format.string(from: value as NSDecimalNumber) ?? "0"
    }

    /// The number as it is typed: the comma and the zeros after it stay.
    private static func show(typed: String) -> String {
        let parts = typed.split(separator: ".", omittingEmptySubsequences: false)
        let whole = Decimal(string: parts[0].filter(\.isNumber)).map(show) ?? "0"
        return (typed.hasPrefix("-") ? "-" : "") + whole + (parts.count > 1 ? (format.decimalSeparator ?? ",") + parts[1] : "")
    }

    /// A key of the keyboard.
    static func key(for character: Character) -> Key? {
        switch character {
        case "0"..."9":       return character.wholeNumberValue.map(Key.digit)
        case ",", ".":        return .comma
        case "+":             return .op(.add)
        case "-":             return .op(.subtract)
        case "*", "x", "×":   return .op(.multiply)
        case "/", ":", "÷":   return .op(.divide)
        case "%":             return .percent
        case "=", "\r", "\u{3}": return .equals
        case "\u{7F}":        return .delete
        case "c":             return .clear
        default:              return nil
        }
    }
}

struct CalculatorCard: View {
    /// What was typed stays there while the notch is closed.
    @MainActor final class Memory: ObservableObject {
        static let shared = Memory()
        @Published var calculator = Calculator()
    }

    @ObservedObject private var memory = Memory.shared
    @FocusState private var hasKeyboard: Bool

    private let rows: [[Calculator.Key]] = [
        [.digit(7), .digit(8), .digit(9), .clear, .op(.divide)],
        [.digit(4), .digit(5), .digit(6), .sign, .op(.multiply)],
        [.digit(1), .digit(2), .digit(3), .percent, .op(.subtract)],
        [.digit(0), .comma, .delete, .equals, .op(.add)],
    ]

    var body: some View {
        let calculator = memory.calculator
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(calculator.line).font(.system(size: 11)).foregroundColor(.white.opacity(0.5)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 0)
                Text(calculator.display)
                    .font(.system(size: 24, weight: .light).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .layoutPriority(1)
                    .textSelection(.enabled)
            }
            .padding(.horizontal, 6)
            .frame(height: 28)
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(row, id: \.self) { key in CalculatorKey(key: key, calculator: calculator) { press(key) } }
                }
            }
        }
        .focusable()
        .focusEffectDisabled()
        .focused($hasKeyboard)
        .onAppear { hasKeyboard = true }
        .onKeyPress { typed in
            guard typed.modifiers.isDisjoint(with: [.command, .control]),
                  let character = typed.characters.first, let key = Calculator.key(for: character) else { return .ignored }
            press(key)
            return .handled
        }
    }

    private func press(_ key: Calculator.Key) {
        hasKeyboard = true
        memory.calculator.press(key)
    }
}

private struct CalculatorKey: View {
    let key: Calculator.Key
    let calculator: Calculator
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Group {
                switch key {
                case .digit(let digit): Text("\(digit)")
                case .comma:   Text(Locale.current.decimalSeparator ?? ",")
                case .op(let op): Image(systemName: symbol(op))
                case .equals:  Image(systemName: "equal")
                case .percent: Image(systemName: "percent")
                case .sign:    Image(systemName: "plus.forwardslash.minus")
                case .delete:  Image(systemName: "delete.left")
                case .clear:   Text(calculator.isClear ? "AC" : "C")
                }
            }
            .font(.system(size: 14, weight: .medium))
        }
        .buttonStyle(Style(background: colors.0, text: colors.1))
    }

    private func symbol(_ op: Calculator.Operator) -> String {
        switch op {
        case .add: return "plus"
        case .subtract: return "minus"
        case .multiply: return "multiply"
        case .divide: return "divide"
        }
    }

    /// Apple's: orange on the right, light grey for the functions, dark grey for the digits.
    private var colors: (Color, Color) {
        let orange = Color(hex: "#FF9F0A")
        switch key {
        case .op(let op):           return calculator.pending == op ? (.white, orange) : (orange, .white)
        case .equals:               return (orange, .white)
        case .clear, .sign, .percent: return (Color(hex: "#A5A5A5"), .black)
        default:                    return (Color(hex: "#333333"), .white)
        }
    }

    private struct Style: ButtonStyle {
        let background: Color, text: Color
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundColor(text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Capsule().fill(background).brightness(configuration.isPressed ? 0.2 : 0))
                .contentShape(Capsule())
        }
    }
}
