import Foundation

struct NaturalDateParseResult: Equatable, Sendable {
    let cleanedTitle: String
    let detectedDate: Date?
    let matchedExpression: String?
}

enum NaturalDateParser {
    private static let weekdayMap: [Character: Int] = [
        "日": 1, "天": 1,
        "一": 2, "二": 3, "三": 4, "四": 5, "五": 6, "六": 7
    ]

    static func parse(_ input: String, referenceDate: Date = Date()) -> NaturalDateParseResult {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return NaturalDateParseResult(cleanedTitle: "", detectedDate: nil, matchedExpression: nil)
        }

        let calendar = Calendar.current
        var working = trimmed
        var matchedParts: [String] = []
        var targetDay: Date? = nil
        var hasExplicitDay = false

        // 1. Relative day expressions
        let relativePatterns: [(pattern: String, resolver: (NSTextCheckingResult, NSString) -> Date?)] = [
            ("大后天", { _, _ in calendar.date(byAdding: .day, value: 3, to: referenceDate) }),
            ("后天", { _, _ in calendar.date(byAdding: .day, value: 2, to: referenceDate) }),
            ("明早", { _, _ in calendar.date(byAdding: .day, value: 1, to: referenceDate) }),
            ("明晚", { _, _ in calendar.date(byAdding: .day, value: 1, to: referenceDate) }),
            ("明天", { _, _ in calendar.date(byAdding: .day, value: 1, to: referenceDate) }),
            ("今早", { _, _ in referenceDate }),
            ("今晚", { _, _ in referenceDate }),
            ("今天", { _, _ in referenceDate }),
            ("(\\d{1,2})\\s*天后", { match, ns in
                let raw = ns.substring(with: match.range(at: 1))
                guard let days = Int(raw), days >= 0 else { return nil }
                return calendar.date(byAdding: .day, value: days, to: referenceDate)
            }),
            ("下周([一二三四五六日天])", { match, ns in
                let ch = ns.substring(with: match.range(at: 1)).first ?? "一"
                guard let targetWeekday = weekdayMap[ch] else { return nil }
                return nextWeekdayDate(targetWeekday: targetWeekday, forceNextWeek: true, from: referenceDate, calendar: calendar)
            }),
            ("(?:本周|这周|周)([一二三四五六日天])", { match, ns in
                let ch = ns.substring(with: match.range(at: 1)).first ?? "一"
                guard let targetWeekday = weekdayMap[ch] else { return nil }
                return nextWeekdayDate(targetWeekday: targetWeekday, forceNextWeek: false, from: referenceDate, calendar: calendar)
            })
        ]

        var impliedPeriod: String? = nil

        for (pattern, resolver) in relativePatterns {
            if let match = firstMatch(pattern: pattern, in: working) {
                let ns = working as NSString
                let token = ns.substring(with: match.range)
                if let resolved = resolver(match, ns) {
                    targetDay = resolved
                    hasExplicitDay = true
                    matchedParts.append(token)
                    if token.contains("早") { impliedPeriod = "早上" }
                    if token.contains("晚") { impliedPeriod = "晚上" }
                    working = ns.replacingCharacters(in: match.range, with: " ")
                    break
                }
            }
        }

        // 2. Explicit time expressions
        var resolvedHour: Int? = nil
        var resolvedMinute: Int? = nil
        var hasExplicitTime = false

        let timePattern = "(上午|早上|凌晨|中午|下午|晚上|晚间)?\\s*(\\d{1,2})\\s*[:：点时]\\s*(\\d{1,2}|半)?\\s*分?"
        if let match = firstMatch(pattern: timePattern, in: working) {
            let ns = working as NSString
            let token = ns.substring(with: match.range).trimmingCharacters(in: .whitespaces)
            let period = match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : (impliedPeriod ?? "")
            let hourRaw = ns.substring(with: match.range(at: 2))
            if var hour = Int(hourRaw), (0...23).contains(hour) {
                var minute = 0
                if match.range(at: 3).location != NSNotFound {
                    let minRaw = ns.substring(with: match.range(at: 3))
                    if minRaw == "半" {
                        minute = 30
                    } else if let m = Int(minRaw), (0...59).contains(m) {
                        minute = m
                    }
                }
                if ["下午", "晚上", "晚间"].contains(period), (1...11).contains(hour) {
                    hour += 12
                } else if period == "中午", (1...10).contains(hour) {
                    hour += 12
                } else if ["上午", "早上", "凌晨"].contains(period), hour == 12 {
                    hour = 0
                }
                resolvedHour = hour
                resolvedMinute = minute
                hasExplicitTime = true
                matchedParts.append(token)
                working = ns.replacingCharacters(in: match.range, with: " ")
            }
        } else {
            // Standalone period keywords
            let periodPattern = "(凌晨|早上|上午|中午|下午|晚上|晚间)"
            if let match = firstMatch(pattern: periodPattern, in: working) {
                let ns = working as NSString
                let period = ns.substring(with: match.range)
                let defaultTime = defaultHourMinute(for: period)
                resolvedHour = defaultTime.hour
                resolvedMinute = defaultTime.minute
                hasExplicitTime = true
                matchedParts.append(period)
                working = ns.replacingCharacters(in: match.range, with: " ")
            } else if let impliedPeriod {
                let defaultTime = defaultHourMinute(for: impliedPeriod)
                resolvedHour = defaultTime.hour
                resolvedMinute = defaultTime.minute
                hasExplicitTime = true
            }
        }

        guard hasExplicitDay || hasExplicitTime else {
            return NaturalDateParseResult(cleanedTitle: trimmed, detectedDate: nil, matchedExpression: nil)
        }

        let baseDay = targetDay ?? referenceDate
        var comps = calendar.dateComponents([.year, .month, .day], from: baseDay)
        comps.hour = resolvedHour ?? 9
        comps.minute = resolvedMinute ?? 0
        comps.second = 0

        var detected = calendar.date(from: comps)
        // If user only wrote a time (no day) and that time already passed today, bump to tomorrow
        if !hasExplicitDay, let candidate = detected, candidate <= referenceDate {
            detected = calendar.date(byAdding: .day, value: 1, to: candidate)
        }

        let cleaned = working
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,、；;")))

        let finalTitle = cleaned.isEmpty ? trimmed : cleaned
        let expression = matchedParts.joined(separator: " ")
        return NaturalDateParseResult(
            cleanedTitle: finalTitle,
            detectedDate: detected,
            matchedExpression: expression.isEmpty ? nil : expression
        )
    }

    private static func defaultHourMinute(for period: String) -> (hour: Int, minute: Int) {
        switch period {
        case "凌晨": return (7, 0)
        case "早上", "上午": return (9, 0)
        case "中午": return (12, 0)
        case "下午": return (14, 0)
        case "晚上", "晚间": return (19, 30)
        default: return (9, 0)
        }
    }

    private static func firstMatch(pattern: String, in text: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, options: [], range: range)
    }

    private static func nextWeekdayDate(
        targetWeekday: Int,
        forceNextWeek: Bool,
        from referenceDate: Date,
        calendar: Calendar
    ) -> Date? {
        let currentWeekday = calendar.component(.weekday, from: referenceDate)
        var diff = targetWeekday - currentWeekday
        if forceNextWeek {
            // Compute days until next week's target weekday (Mon-based week offset)
            let daysToEndOfWeek = (8 - currentWeekday) % 7
            let offsetFromMonday = (targetWeekday == 1 ? 6 : targetWeekday - 2)
            let currentFromMonday = (currentWeekday == 1 ? 6 : currentWeekday - 2)
            diff = (7 - currentFromMonday) + offsetFromMonday
            _ = daysToEndOfWeek
        } else if diff < 0 {
            diff += 7
        }
        return calendar.date(byAdding: .day, value: diff, to: referenceDate)
    }
}
