import Foundation

/// Time zone answers for the ring's search: "3pm IST in PST", "time in tokyo", "now in new york".
enum TimeZoneTool {
    private struct Zone {
        let tz: TimeZone
        let label: String
        let abbreviated: Bool
    }

    private static let abbreviations: [String: String] = [
        "utc": "UTC", "gmt": "GMT", "ist": "Asia/Kolkata",
        "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "pt": "America/Los_Angeles",
        "est": "America/New_York", "edt": "America/New_York", "et": "America/New_York",
        "cst": "America/Chicago", "cdt": "America/Chicago", "ct": "America/Chicago",
        "mst": "America/Denver", "mdt": "America/Denver", "mt": "America/Denver",
        "akst": "America/Anchorage", "hst": "Pacific/Honolulu",
        "bst": "Europe/London", "cet": "Europe/Paris", "cest": "Europe/Paris",
        "eet": "Europe/Athens", "eest": "Europe/Athens", "wet": "Europe/Lisbon", "msk": "Europe/Moscow",
        "jst": "Asia/Tokyo", "kst": "Asia/Seoul", "sgt": "Asia/Singapore", "hkt": "Asia/Hong_Kong",
        "pkt": "Asia/Karachi", "gst": "Asia/Dubai", "aest": "Australia/Sydney", "aedt": "Australia/Sydney",
        "acst": "Australia/Adelaide", "awst": "Australia/Perth", "nzst": "Pacific/Auckland",
        "nzdt": "Pacific/Auckland", "sast": "Africa/Johannesburg", "wat": "Africa/Lagos",
        "eat": "Africa/Nairobi", "brt": "America/Sao_Paulo"
    ]

    private static let places: [String: String] = [
        "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata", "new delhi": "Asia/Kolkata", "bangalore": "Asia/Kolkata",
        "bengaluru": "Asia/Kolkata", "chennai": "Asia/Kolkata", "hyderabad": "Asia/Kolkata", "pune": "Asia/Kolkata",
        "india": "Asia/Kolkata", "nyc": "America/New_York", "new york": "America/New_York",
        "la": "America/Los_Angeles", "sf": "America/Los_Angeles", "san francisco": "America/Los_Angeles",
        "seattle": "America/Los_Angeles", "uk": "Europe/London", "england": "Europe/London",
        "japan": "Asia/Tokyo", "china": "Asia/Shanghai", "beijing": "Asia/Shanghai", "germany": "Europe/Berlin",
        "france": "Europe/Paris", "spain": "Europe/Madrid", "italy": "Europe/Rome", "uae": "Asia/Dubai",
        "australia": "Australia/Sydney", "korea": "Asia/Seoul", "russia": "Europe/Moscow",
        "brazil": "America/Sao_Paulo", "canada": "America/Toronto", "mexico city": "America/Mexico_City",
        "pakistan": "Asia/Karachi", "bangladesh": "Asia/Dhaka", "sri lanka": "Asia/Colombo",
        "nepal": "Asia/Kathmandu", "thailand": "Asia/Bangkok", "vietnam": "Asia/Ho_Chi_Minh",
        "indonesia": "Asia/Jakarta", "philippines": "Asia/Manila", "saudi arabia": "Asia/Riyadh",
        "south africa": "Africa/Johannesburg", "nigeria": "Africa/Lagos", "kenya": "Africa/Nairobi",
        "new zealand": "Pacific/Auckland"
    ]

    private static func resolve(_ name: String) -> Zone? {
        let n = name.lowercased().trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty else { return nil }
        if ["here", "local", "me"].contains(n) { return Zone(tz: TimeZone.current, label: "local", abbreviated: false) }
        if let id = abbreviations[n], let tz = TimeZone(identifier: id) {
            return Zone(tz: tz, label: n.uppercased(), abbreviated: true)
        }
        if let id = places[n], let tz = TimeZone(identifier: id) {
            return Zone(tz: tz, label: n.capitalized, abbreviated: false)
        }
        let key = n.replacingOccurrences(of: " ", with: "_")
        for id in TimeZone.knownTimeZoneIdentifiers {
            let last = id.split(separator: "/").last.map { String($0).lowercased() } ?? ""
            if last == key, let tz = TimeZone(identifier: id) {
                return Zone(tz: tz, label: n.capitalized, abbreviated: false)
            }
        }
        return nil
    }

    private static func parseTime(_ s: String) -> (hour: Int, minute: Int)? {
        let t = s.lowercased().replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces)
        if t == "noon" { return (12, 0) }
        if t == "midnight" { return (0, 0) }
        guard let re = try? NSRegularExpression(pattern: #"^(\d{1,2})(?::(\d{2}))?\s*(am|pm)?$"#),
              let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) else { return nil }
        func group(_ i: Int) -> String? {
            guard let r = Range(m.range(at: i), in: t) else { return nil }
            return String(t[r])
        }
        guard var hour = group(1).flatMap({ Int($0) }) else { return nil }
        let minute = group(2).flatMap { Int($0) } ?? 0
        let ampm = group(3)
        if group(2) == nil && ampm == nil { return nil }            // a bare "3" isn't a time
        if let ap = ampm {
            guard (1...12).contains(hour) else { return nil }
            if ap == "pm" && hour != 12 { hour += 12 }
            if ap == "am" && hour == 12 { hour = 0 }
        } else {
            guard hour <= 23 else { return nil }
        }
        guard minute < 60 else { return nil }
        return (hour, minute)
    }

    private static func firstMatch(_ pattern: String, in text: String) -> [String?]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: text).map { String(text[$0]) }
        }
    }

    private static func name(_ z: Zone, at date: Date) -> String {
        if z.abbreviated, let ab = z.tz.abbreviation(for: date), !ab.hasPrefix("GMT+"), !ab.hasPrefix("GMT-") {
            return ab
        }
        return z.label
    }

    private static func clock(_ date: Date, in tz: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "h:mm a"
        f.timeZone = tz
        return f.string(from: date)
    }

    private static func dayDifference(_ date: Date, from a: TimeZone, to b: TimeZone) -> Int {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC") ?? TimeZone.current
        func day(_ tz: TimeZone) -> Date {
            var c = Calendar(identifier: .gregorian)
            c.timeZone = tz
            let parts = c.dateComponents([.year, .month, .day], from: date)
            return utc.date(from: parts) ?? date
        }
        return Int((day(b).timeIntervalSince(day(a)) / 86400).rounded())
    }

    /// An answer plus a short badge, or nil when the text isn't a time zone question.
    static func answer(_ raw: String) -> (text: String, badge: String)? {
        let q = raw.lowercased().trimmingCharacters(in: .whitespaces)
        guard q.count >= 4 else { return nil }

        // "3pm ist in pst", "15:30 new york to london", "3pm in tokyo", "now in dubai"
        let conv = #"^(\d{1,2}(?::\d{2})?\s*(?:a\.?m\.?|p\.?m\.?)?|noon|midnight|now)\s+(?:(.+?)\s+)?(?:in|to|into)\s+(.+)$"#
        if let g = firstMatch(conv, in: q), g.count >= 4, let timeText = g[1], let targetText = g[3] {
            guard let target = resolve(targetText) else { return nil }
            var source = Zone(tz: TimeZone.current, label: "local", abbreviated: false)
            if let s = g[2] {
                guard let z = resolve(s) else { return nil }
                source = z
            }
            let instant: Date
            let isNow = timeText == "now"
            if isNow {
                instant = Date()
            } else {
                guard let t = parseTime(timeText) else { return nil }
                var cal = Calendar(identifier: .gregorian)
                cal.timeZone = source.tz
                var comps = cal.dateComponents([.year, .month, .day], from: Date())
                comps.hour = t.hour
                comps.minute = t.minute
                comps.second = 0
                guard let d = cal.date(from: comps) else { return nil }
                instant = d
            }
            return format(instant, source: isNow ? nil : source, target: target)
        }

        // "time in tokyo", "what time is it in london", "tokyo time"
        let nowIn = #"^(?:what(?:'s| is)?\s+)?(?:the\s+)?(?:current\s+)?time\s+(?:is\s+it\s+)?(?:in|at)\s+(.+)$"#
        if let g = firstMatch(nowIn, in: q), g.count >= 2, let place = g[1], let target = resolve(place) {
            return format(Date(), source: nil, target: target)
        }
        if let g = firstMatch(#"^(.+?)\s+time$"#, in: q), g.count >= 2, let place = g[1], let target = resolve(place) {
            return format(Date(), source: nil, target: target)
        }
        return nil
    }

    private static func format(_ date: Date, source: Zone?, target: Zone) -> (text: String, badge: String)? {
        let targetClock = clock(date, in: target.tz)
        let badge = targetClock.replacingOccurrences(of: " ", with: "").lowercased()
        let targetName = name(target, at: date)

        guard let source = source else {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "EEE d MMM"
            f.timeZone = target.tz
            return ("\(targetName): \(targetClock), \(f.string(from: date))", badge)
        }
        let diff = dayDifference(date, from: source.tz, to: target.tz)
        let day = diff == 0 ? "same day" : (diff == 1 ? "next day" : (diff == -1 ? "previous day" : "\(diff) days"))
        let sourceClock = clock(date, in: source.tz)
        return ("\(sourceClock) \(name(source, at: date)) = \(targetClock) \(targetName) (\(day))", badge)
    }
}
