import SwiftUI
import AppKit

// MARK: - Expression engine

enum CalcError: Error {
    case syntax, divZero, domain
    case unknown(String)

    var message: String {
        switch self {
        case .syntax: return "Check the expression"
        case .divZero: return "Can't divide by zero"
        case .domain: return "Not defined for that value"
        case .unknown(let n): return "Unknown name: \(n)"
        }
    }
}

indirect enum CNode {
    case num(Double)
    case const(String)
    case neg(CNode)
    case bin(Character, CNode, CNode)     // + - * / ^ and "m" (mod)
    case fact(CNode)
    case pct(CNode)
    case fn(String, [CNode])
}

enum CTok: Equatable {
    case num(Double)
    case id(String)
    case op(Character)
    case lp, rp, comma
}

private func tokenize(_ s: String) throws -> [CTok] {
    var out: [CTok] = []
    let chars = Array(s)
    var i = 0
    func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    while i < chars.count {
        let c = chars[i]
        if c == " " || c == "\t" { i += 1; continue }

        if isDigit(c) || c == "." {
            var j = i
            var seenDot = false
            while j < chars.count, isDigit(chars[j]) || (chars[j] == "." && !seenDot) {
                if chars[j] == "." { seenDot = true }
                j += 1
            }
            // exponent such as 1e5 or 2.5e-3
            if j + 1 < chars.count, chars[j] == "e" {
                var k = j + 1
                if chars[k] == "+" || chars[k] == "-" { k += 1 }
                if k < chars.count, isDigit(chars[k]) {
                    while k < chars.count, isDigit(chars[k]) { k += 1 }
                    j = k
                }
            }
            guard let v = Double(String(chars[i..<j])) else { throw CalcError.syntax }
            out.append(.num(v))
            i = j
            continue
        }

        if c.isLetter {
            var j = i
            while j < chars.count, chars[j].isLetter || (j > i && isDigit(chars[j])) { j += 1 }
            out.append(.id(String(chars[i..<j])))
            i = j
            continue
        }

        switch c {
        case "+", "-", "*", "/", "^", "!", "%": out.append(.op(c))
        case "(": out.append(.lp)
        case ")": out.append(.rp)
        case ",": out.append(.comma)
        default: throw CalcError.syntax
        }
        i += 1
    }
    return out
}

private struct CParser {
    var toks: [CTok]
    var p = 0

    static let funcs: Set<String> = [
        "sqrt", "cbrt", "root", "sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
        "asinh", "acosh", "atanh", "log", "ln", "log2", "exp", "abs", "floor", "ceil", "round", "trunc",
        "sign", "min", "max", "pow", "fact", "deg", "rad", "mod"
    ]
    static let consts: Set<String> = ["pi", "e", "tau", "phi", "ans"]

    func peek() -> CTok? { p < toks.count ? toks[p] : nil }

    mutating func parse() throws -> CNode {
        let n = try expr()
        guard p == toks.count else { throw CalcError.syntax }
        return n
    }

    mutating func expr() throws -> CNode {
        var l = try term()
        while let t = peek(), case .op(let o) = t, o == "+" || o == "-" {
            p += 1
            let r = try term()
            l = .bin(o, l, r)
        }
        return l
    }

    private func startsFactor(_ t: CTok) -> Bool {
        switch t {
        case .num, .lp: return true
        case .id(let n): return n != "mod"
        default: return false
        }
    }

    mutating func term() throws -> CNode {
        var l = try unary()
        while let t = peek() {
            if case .op(let o) = t, o == "*" || o == "/" {
                p += 1
                let r = try unary()
                l = .bin(o, l, r)
            } else if case .id(let name) = t, name == "mod" {
                p += 1
                let r = try unary()
                l = .bin("m", l, r)
            } else if case .op(let o) = t, o == "%" {
                p += 1                                   // "10 % 3": a percent sign followed by a value means modulo
                let r = try unary()
                l = .bin("m", l, r)
            } else if startsFactor(t) {
                let r = try unary()          // implicit multiplication: 2pi, 3(4), 2 sqrt(9)
                l = .bin("*", l, r)
            } else {
                break
            }
        }
        return l
    }

    mutating func unary() throws -> CNode {
        if let t = peek(), case .op(let o) = t, o == "-" || o == "+" {
            p += 1
            let v = try unary()
            return o == "-" ? .neg(v) : v
        }
        return try power()
    }

    mutating func power() throws -> CNode {
        let base = try postfix()
        if let t = peek(), case .op(let o) = t, o == "^" {
            p += 1
            let ex = try unary()
            return .bin("^", base, ex)
        }
        return base
    }

    mutating func postfix() throws -> CNode {
        var n = try primary()
        while let t = peek(), case .op(let o) = t, o == "!" || o == "%" {
            if o == "%", p + 1 < toks.count, startsFactor(toks[p + 1]) { break }     // modulo, handled in term()
            p += 1
            n = o == "!" ? .fact(n) : .pct(n)
        }
        return n
    }

    mutating func primary() throws -> CNode {
        guard let t = peek() else { throw CalcError.syntax }
        p += 1
        switch t {
        case .num(let v):
            return .num(v)
        case .lp:
            let e = try expr()
            guard peek() == .rp else { throw CalcError.syntax }
            p += 1
            return e
        case .id(let name):
            if CParser.consts.contains(name) { return .const(name) }
            guard CParser.funcs.contains(name) else { throw CalcError.unknown(name) }
            if peek() == .lp {
                p += 1
                var args: [CNode] = []
                if peek() == .rp { p += 1; return .fn(name, args) }
                while true {
                    args.append(try expr())
                    if peek() == .comma { p += 1; continue }
                    guard peek() == .rp else { throw CalcError.syntax }
                    p += 1
                    break
                }
                return .fn(name, args)
            }
            let arg = try power()            // "sqrt 16"
            return .fn(name, [arg])
        default:
            throw CalcError.syntax
        }
    }
}

private struct CalcContext {
    var degrees: Bool
    var ans: Double
}

private func clean(_ v: Double) -> Double { abs(v) < 1e-12 ? 0 : v }

private func eval(_ n: CNode, _ ctx: CalcContext) throws -> Double {
    switch n {
    case .num(let v): return v
    case .const(let c):
        switch c {
        case "pi": return Double.pi
        case "e": return M_E
        case "tau": return 2 * Double.pi
        case "phi": return (1 + sqrt(5.0)) / 2
        default: return ctx.ans
        }
    case .neg(let x): return -(try eval(x, ctx))
    case .pct(let x): return try eval(x, ctx) / 100
    case .fact(let x):
        let v = try eval(x, ctx)
        guard v >= 0 else { throw CalcError.domain }
        if v == v.rounded() && v <= 170 {
            var r = 1.0
            if v >= 2 { for k in 2...Int(v) { r *= Double(k) } }
            return r
        }
        guard v <= 170 else { throw CalcError.domain }
        return tgamma(v + 1)
    case .bin(let op, let l, let r):
        let a = try eval(l, ctx)
        if (op == "+" || op == "-"), case .pct(let inner) = r {
            let pct = try eval(inner, ctx)           // 100 + 10% means 100 + 10% of 100
            return op == "+" ? a + a * pct / 100 : a - a * pct / 100
        }
        let b = try eval(r, ctx)
        switch op {
        case "+": return a + b
        case "-": return a - b
        case "*": return a * b
        case "/":
            guard b != 0 else { throw CalcError.divZero }
            return a / b
        case "m":
            guard b != 0 else { throw CalcError.divZero }
            return a - b * floor(a / b)
        case "^":
            let v = pow(a, b)
            guard v.isFinite else { throw CalcError.domain }
            return v
        default: throw CalcError.syntax
        }
    case .fn(let name, let argNodes):
        let a = try argNodes.map { try eval($0, ctx) }
        func need(_ n: Int) throws { guard a.count == n else { throw CalcError.syntax } }
        func rad(_ x: Double) -> Double { ctx.degrees ? x * Double.pi / 180 : x }
        func deg(_ x: Double) -> Double { ctx.degrees ? x * 180 / Double.pi : x }

        switch name {
        case "sqrt":
            try need(1); guard a[0] >= 0 else { throw CalcError.domain }; return sqrt(a[0])
        case "cbrt":
            try need(1); return cbrt(a[0])
        case "root":
            try need(2)                                  // root(n, x): root(3, 27) = 3
            let n = a[0], x = a[1]
            guard n != 0 else { throw CalcError.divZero }
            if x < 0 {
                guard n == n.rounded(), Int(n) % 2 != 0 else { throw CalcError.domain }
                return -pow(-x, 1 / n)
            }
            return pow(x, 1 / n)
        case "sin": try need(1); return clean(sin(rad(a[0])))
        case "cos": try need(1); return clean(cos(rad(a[0])))
        case "tan":
            try need(1)
            let c = cos(rad(a[0]))
            guard abs(c) > 1e-12 else { throw CalcError.domain }
            return clean(tan(rad(a[0])))
        case "asin": try need(1); guard abs(a[0]) <= 1 else { throw CalcError.domain }; return deg(asin(a[0]))
        case "acos": try need(1); guard abs(a[0]) <= 1 else { throw CalcError.domain }; return deg(acos(a[0]))
        case "atan": try need(1); return deg(atan(a[0]))
        case "sinh": try need(1); return sinh(a[0])
        case "cosh": try need(1); return cosh(a[0])
        case "tanh": try need(1); return tanh(a[0])
        case "asinh": try need(1); return asinh(a[0])
        case "acosh": try need(1); guard a[0] >= 1 else { throw CalcError.domain }; return acosh(a[0])
        case "atanh": try need(1); guard abs(a[0]) < 1 else { throw CalcError.domain }; return atanh(a[0])
        case "log":
            if a.count == 2 {                            // log(x, base)
                guard a[0] > 0, a[1] > 0, a[1] != 1 else { throw CalcError.domain }
                return log(a[0]) / log(a[1])
            }
            try need(1); guard a[0] > 0 else { throw CalcError.domain }; return log10(a[0])
        case "ln": try need(1); guard a[0] > 0 else { throw CalcError.domain }; return log(a[0])
        case "log2": try need(1); guard a[0] > 0 else { throw CalcError.domain }; return log2(a[0])
        case "exp": try need(1); return exp(a[0])
        case "abs": try need(1); return abs(a[0])
        case "floor": try need(1); return floor(a[0])
        case "ceil": try need(1); return ceil(a[0])
        case "round": try need(1); return a[0].rounded()
        case "trunc": try need(1); return trunc(a[0])
        case "sign": try need(1); return a[0] > 0 ? 1 : (a[0] < 0 ? -1 : 0)
        case "min": guard !a.isEmpty else { throw CalcError.syntax }; return a.min() ?? 0
        case "max": guard !a.isEmpty else { throw CalcError.syntax }; return a.max() ?? 0
        case "pow": try need(2); return pow(a[0], a[1])
        case "fact": try need(1); return try eval(.fact(.num(a[0])), ctx)
        case "deg": try need(1); return a[0] * 180 / Double.pi
        case "rad": try need(1); return a[0] * Double.pi / 180
        case "mod":
            try need(2)
            guard a[1] != 0 else { throw CalcError.divZero }
            return a[0] - a[1] * floor(a[0] / a[1])
        default: throw CalcError.unknown(name)
        }
    }
}

enum Calculator {
    /// The last answer, available as `ans`.
    static var ans: Double = 0

    static func evaluate(_ input: String) throws -> Double {
        var s = input.lowercased()
        for (a, b) in [("×", "*"), ("÷", "/"), ("−", "-"), ("·", "*"), ("**", "^"), ("²", "^2"), ("³", "^3"),
                       ("√", "sqrt "), ("∛", "cbrt "), ("π", "pi")] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        // "15% of 80" -> "(15/100)*80"
        s = s.replacingOccurrences(of: #"(\d+(?:\.\d+)?)\s*%\s*of\s*"#, with: "($1/100)*", options: .regularExpression)

        s = normalizeSeparators(s)

        var parser = CParser(toks: try tokenize(s))
        let node = try parser.parse()
        let v = try eval(node, CalcContext(degrees: AppState.shared.angleDegrees, ans: ans))
        guard v.isFinite else { throw CalcError.domain }
        return v
    }

    /// "1,000 + 5" and "1,00,000" (thousands) and "3,14" (decimal comma) work when no function call is involved.
    private static func normalizeSeparators(_ input: String) -> String {
        guard input.contains(","), !input.contains(where: { $0.isLetter }), !input.contains("(") else { return input }
        var s = input
        if let re = try? NSRegularExpression(pattern: #"\d{1,3}(?:,\d{2,3})+(?:\.\d+)?"#) {
            let ns = s as NSString
            for m in re.matches(in: s, range: NSRange(location: 0, length: ns.length)).reversed() {
                let grouped = ns.substring(with: m.range).replacingOccurrences(of: ",", with: "")
                s = (s as NSString).replacingCharacters(in: m.range, with: grouped)
            }
        }
        // whatever is left between digits is a decimal comma
        s = s.replacingOccurrences(of: #"(\d),(\d)"#, with: "$1.$2", options: .regularExpression)
        return s
    }

    static func format(_ v: Double) -> String {
        if v == 0 { return "0" }
        if v == v.rounded(), abs(v) < 1e15 { return String(format: "%.0f", v) }
        let mag = abs(v)
        guard mag >= 1e-4, mag < 1e15 else { return String(format: "%.12g", v) }
        // 12 significant digits, written out in full (no "1e-05" for ordinary small numbers)
        let decimals = min(15, max(0, 11 - Int(floor(log10(mag)))))
        var out = String(format: "%.\(decimals)f", v)
        if out.contains(".") {
            while out.hasSuffix("0") { out.removeLast() }
            if out.hasSuffix(".") { out.removeLast() }
        }
        return out
    }

    /// True when the text looks like maths (so the ring search can show an answer).
    static func looksLikeMath(_ input: String) -> Bool {
        let t = input.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty, t.contains(where: { $0.isNumber }) else { return false }
        if t.range(of: #"^[-+]?[0-9.]+$"#, options: .regularExpression) != nil { return false }       // just a number
        if t.range(of: #"^\d{1,4}[-/]\d{1,2}[-/]\d{1,4}$"#, options: .regularExpression) != nil { return false }  // a date
        // phone numbers, ISBNs, part numbers: unspaced digit groups joined by hyphens, with a long group or 3+ groups
        if t.range(of: #"^\d+(?:-\d+)+$"#, options: .regularExpression) != nil {
            let groups = t.split(separator: "-")
            if groups.count >= 3 || groups.contains(where: { $0.count >= 3 }) { return false }
        }
        let ops = "+-*/^!%×÷√∛²³("
        if t.contains(where: { ops.contains($0) }) { return true }
        if t.contains("pi") || t.contains("π") { return true }
        return ["sqrt", "cbrt", "sin", "cos", "tan", "log", "ln", "exp", "abs", "root", "mod"].contains { t.contains($0) }
    }

    static func searchResult(_ input: String) -> String? {
        guard looksLikeMath(input), let v = try? evaluate(input) else { return nil }
        return format(v)
    }

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        if let v = Double(text) { ans = v }
        ToastCenter.shared.show(title: text, subtitle: "Copied to clipboard", symbol: "equal.circle.fill", duration: 2.5)
    }
}

// MARK: - Calculator window

private struct CalcKey: Identifiable {
    enum Kind { case insert(String), equals, back, clear, copy, angle }
    let id = UUID()
    let label: String
    let kind: Kind
    var accent = false
}

struct CalcView: View {
    @ObservedObject var state = AppState.shared
    @State private var expr = ""
    @State private var history: [(expr: String, result: String)] = []
    /// True right after "=": the next number starts a fresh sum instead of gluing onto the answer.
    @State private var justEvaluated = false
    @FocusState private var focused: Bool

    private let keys: [CalcKey] = [
        CalcKey(label: "sin", kind: .insert("sin(")), CalcKey(label: "cos", kind: .insert("cos(")),
        CalcKey(label: "tan", kind: .insert("tan(")), CalcKey(label: "ln", kind: .insert("ln(")),
        CalcKey(label: "log", kind: .insert("log(")),
        CalcKey(label: "asin", kind: .insert("asin(")), CalcKey(label: "acos", kind: .insert("acos(")),
        CalcKey(label: "atan", kind: .insert("atan(")), CalcKey(label: "√", kind: .insert("sqrt(")),
        CalcKey(label: "∛", kind: .insert("cbrt(")),
        CalcKey(label: "x²", kind: .insert("^2")), CalcKey(label: "xʸ", kind: .insert("^")),
        CalcKey(label: "n!", kind: .insert("!")), CalcKey(label: "%", kind: .insert("%")),
        CalcKey(label: "π", kind: .insert("pi")),
        CalcKey(label: "(", kind: .insert("(")), CalcKey(label: ")", kind: .insert(")")),
        CalcKey(label: "ans", kind: .insert("ans")), CalcKey(label: "⌫", kind: .back),
        CalcKey(label: "C", kind: .clear),
        CalcKey(label: "7", kind: .insert("7")), CalcKey(label: "8", kind: .insert("8")),
        CalcKey(label: "9", kind: .insert("9")), CalcKey(label: "÷", kind: .insert("/"), accent: true),
        CalcKey(label: "×", kind: .insert("*"), accent: true),
        CalcKey(label: "4", kind: .insert("4")), CalcKey(label: "5", kind: .insert("5")),
        CalcKey(label: "6", kind: .insert("6")), CalcKey(label: "−", kind: .insert("-"), accent: true),
        CalcKey(label: "+", kind: .insert("+"), accent: true),
        CalcKey(label: "1", kind: .insert("1")), CalcKey(label: "2", kind: .insert("2")),
        CalcKey(label: "3", kind: .insert("3")), CalcKey(label: "e", kind: .insert(" e ")),
        CalcKey(label: ",", kind: .insert(",")),
        CalcKey(label: "0", kind: .insert("0")), CalcKey(label: ".", kind: .insert(".")),
        CalcKey(label: "=", kind: .equals, accent: true), CalcKey(label: "Copy", kind: .copy),
        CalcKey(label: "DEG", kind: .angle)
    ]

    private var live: (text: String, ok: Bool)? {
        let t = expr.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        do { return ("= " + Calculator.format(try Calculator.evaluate(t)), true) }
        catch let e as CalcError {
            if case .syntax = e { return nil }          // still typing
            return (e.message, false)
        } catch { return nil }
    }

    var body: some View {
        VStack(spacing: 10) {
            TextField("Type or tap, e.g. sqrt(144) + 2^3", text: $expr)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 18, design: .monospaced))
                .focused($focused)
                .onSubmit { commit() }

            HStack {
                Text(live?.text ?? " ")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .foregroundStyle(live?.ok == false ? Color.red : state.accentColor)
                    .lineLimit(1).minimumScaleFactor(0.5)
                Spacer()
            }
            .frame(height: 34)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
                ForEach(keys) { key in
                    Button { press(key) } label: {
                        Text(label(for: key))
                            .font(.system(size: 15, weight: .medium))
                            .frame(maxWidth: .infinity, minHeight: 34)
                            .background(RoundedRectangle(cornerRadius: 8)
                                .fill(key.accent ? state.accentColor.opacity(0.28) : Color.primary.opacity(0.09)))
                    }
                    .buttonStyle(.plain)
                }
            }

            if !history.isEmpty {
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(history.enumerated()), id: \.offset) { _, h in
                            Button { expr += h.result } label: {
                                HStack {
                                    Text(h.expr).foregroundStyle(.secondary).lineLimit(1)
                                    Spacer()
                                    Text("= " + h.result).fontWeight(.medium)
                                }
                                .font(.system(size: 12, design: .monospaced))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 90)
            }
        }
        .padding(14)
        .frame(width: 360)
        .onAppear { focused = true }
    }

    private func label(for key: CalcKey) -> String {
        if case .angle = key.kind { return state.angleDegrees ? "DEG" : "RAD" }
        return key.label
    }

    private func press(_ key: CalcKey) {
        switch key.kind {
        case .insert(let s):
            if justEvaluated, let f = s.trimmingCharacters(in: .whitespaces).first,
               f.isNumber || f == "." || f.isLetter || f == "(" {
                expr = ""                      // a number, constant or function after "=" starts over
            }
            justEvaluated = false
            expr += s
        case .back: if !expr.isEmpty { expr.removeLast() }
        case .clear: expr = ""; justEvaluated = false
        case .equals: commit()
        case .copy: if let l = live, l.ok { Calculator.copy(String(l.text.dropFirst(2))) }
        case .angle: state.angleDegrees.toggle()
        }
        focused = true
    }

    /// Show the answer, copy it, and keep it for chaining.
    private func commit() {
        let t = expr.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, let v = try? Calculator.evaluate(t) else { return }
        let r = Calculator.format(v)
        history.insert((expr: t, result: r), at: 0)
        if history.count > 8 { history.removeLast() }
        Calculator.copy(r)
        Calculator.ans = v
        expr = r
        justEvaluated = true
    }
}

final class CalculatorWindow {
    static let shared = CalculatorWindow()
    private var panel: NSPanel?

    func show() {
        if panel == nil {
            let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 520),
                            styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            p.title = "Calculator"
            p.isFloatingPanel = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: CalcView())
            p.center()
            panel = p
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}
