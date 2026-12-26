//  Copyright © AndreyLysikov
//  SPDX-License-Identifier: Apache-2.0

import Foundation
import NaturalLanguage

enum SpotlightCommandKind {
    case note
    case event
    case reminder
}

enum SpotlightLanguageParser {
    private static let actions: Set<String> = [
        "сделай", "сделать", "создай", "создать", "добавь", "добавить", "напомни", "напомнить",
        "запланируй", "запланировать", "поставь", "поставить", "запиши", "записать",
        "make", "create", "add", "schedule", "remind", "write", "new",
        "erstelle", "erstellen", "füge", "hinzu", "notiere", "plane", "erinnere", "erinnern", "neu", "neue",
        "crée", "créer", "ajoute", "ajouter", "planifie", "planifier", "rappelle", "rappeler", "écris", "écrire", "nouveau", "nouvelle",
        "crea", "creare", "aggiungi", "aggiungere", "pianifica", "pianificare", "ricorda", "ricordare", "scrivi", "scrivere", "nuovo", "nuova",
        "أنشئ", "انشئ", "أضف", "اضف", "كتب", "اكتب", "ذكرني", "ذكر", "جدول",
        "作成", "作って", "追加", "追加して", "書いて", "リマインド", "予定",
        "创建", "創建", "新建", "添加", "新增", "写", "寫", "提醒", "安排",
    ]

    private static let nouns: [SpotlightCommandKind: Set<String>] = [
        .note: [
            "заметка", "заметку", "заметки", "note", "notes", "notiz", "notizen", "nota", "note", "appunto",
            "ملاحظة", "ملاحظات", "メモ", "ノート", "笔记", "筆記", "备忘录", "備忘錄",
        ],
        .event: [
            "событие", "события", "встреча", "встречу", "мероприятие", "event", "meeting", "appointment",
            "termin", "besprechung", "ereignis", "rendez-vous", "événement", "evenement", "réunion", "reunion",
            "appuntamento", "riunione", "incontro", "موعد", "اجتماع", "لقاء", "予定", "会議", "イベント",
            "会议", "會議", "约会", "約會", "日程", "事件", "会面",
        ],
        .reminder: [
            "напоминание", "напоминания", "reminder", "task", "задача", "задачу", "erinnerung", "aufgabe",
            "rappel", "tâche", "tache", "promemoria", "attività", "تذكير", "مهمة", "リマインダー", "タスク",
            "提醒", "任务", "任務",
        ],
    ]

    static func remainder(for kind: SpotlightCommandKind, in text: String) -> String? {
        let tokens = words(in: text)
        if let noun = tokens.first(where: { nouns[kind]?.contains($0.word) == true }),
           tokens[..<noun.index].contains(where: { actions.contains($0.word) })
        {
            return trimmedRemainder(text, after: noun.range)
        }
        if kind == .reminder,
           let action = tokens.first(where: {
               ["напомни", "напомнить", "remind", "erinnere", "erinnern", "rappelle", "rappeler", "ricorda", "ricordare", "ذكرني", "ذكر", "リマインド", "提醒"].contains($0.word)
           })
        {
            return trimmedRemainder(text, after: action.range)
        }
        return nil
    }

    private static func trimmedRemainder(_ text: String, after range: Range<String.Index>) -> String {
        text[range.upperBound...].trimmingCharacters(
            in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ":;—–-"))
        )
    }

    struct SearchRequest {
        let sources: Set<SpotlightSource>?
        let primarySource: SpotlightSource?
        let query: String
    }

    private static let domainMarkers: [SpotlightSource: Set<String>] = [
        .mail: [
            "письм", "писем", "сообщени", "почт", "e-mail", "email", "emails", "mail", "mails", "message", "messages",
            "nachricht", "post", "courriels", "courriel", "courrier", "lettre", "posta", "messagg", "letter",
            "بريد", "رسالة", "رسائل", "メール", "メッセージ", "手紙", "邮件", "郵件", "电邮", "電郵", "信箱", "消息",
        ],
        .calendar: [
            "встреч", "мероприяти", "событ", "календар", "созвон", "собрани", "meeting", "meetings", "event", "events", "calendar", "appointment", "appointments", "call", "calls", "sync",
            "termin", "kalender", "besprechung", "ereignis", "anruf", "rendez-vous", "événement", "evenement", "calendrier", "réunion", "reunion", "appel", "entretien",
            "appuntament", "calendario", "riunione", "chiamata", "incontro", "موعد", "اجتماع", "حدث", "تقويم", "مكالمة", "لقاء",
            "予定", "会議", "イベント", "カレンダー", "打ち合わせ", "面会", "会议", "會議", "约会", "約會", "日程", "事件", "日历", "日曆", "会面", "通话", "通話",
        ],
        .reminders: [
            "напомин", "задач", "reminder", "reminders", "task", "tasks", "erinner", "aufgabe", "rappel", "tâche", "tache", "promemoria", "attività",
            "تذكير", "مهمة", "مهام", "リマインダー", "リマインド", "タスク", "提醒", "任务", "任務",
        ],
        .notes: [
            "замет", "note", "notes", "notiz", "nota", "appunt", "ملاحظ", "メモ", "ノート", "笔记", "筆記", "备忘录", "備忘錄",
        ],
        .contacts: [
            "контакт", "contact", "contacts", "kontakt", "contatt", "جهة اتصال", "جهات الاتصال", "連絡先", "联系人", "聯絡人", "通讯录", "通訊錄",
        ],
        .files: [
            "файл", "документ", "file", "files", "document", "documents", "datei", "dokument", "fichier", "document", "ملف", "ملفات", "مستند", "مستندات",
            "ファイル", "書類", "文書", "文件", "文档", "文檔",
        ],
    ]

    private static let domainPriority: [SpotlightSource] = [.mail, .calendar, .reminders, .notes, .contacts, .files]

    private static let questionPrefixes = [
        "сколько ", "какие ", "какая ", "какой ", "когда ", "где ", "есть ", "покажи ", "найди ", "найти ",
        "what ", "when ", "where ", "how many ", "how much ", "show ", "find ", "list ", "are there ",
        "wie viele ", "wie viel ", "wer ", "was ", "wann ", "wo ", "warum ", "welche ", "welcher ", "welches ",
        "combien ", "qui ", "quoi ", "quand ", "où ", "pourquoi ", "comment ", "quelle ", "quelles ", "quel ", "quels ",
        "quanti ", "quante ", "quanto ", "quanta ", "chi ", "cosa ", "quando ", "dove ", "perché ", "come ", "quali ", "quale ",
        "كم ", "من ", "ماذا ", "متى ", "أين ", "لماذا ", "كيف ", "أي ",
        "誰", "何件", "何人", "何個", "何", "いつ", "どこ", "なぜ", "どう", "どの", "どれくらい", "どのくらい",
        "多少", "什么时候", "何时", "谁", "誰", "什么", "什麼", "哪里", "哪裡", "为什么", "為什麼", "如何", "怎么", "怎麼", "哪个", "哪個",
    ]

    private static let connectors: Set<String> = [
        "у", "меня", "мне", "мои", "моих", "в", "во", "на", "по", "с", "со", "от", "до", "для", "о", "об", "про",
        "а", "и", "ы", "е", "я", "my", "me", "in", "on", "at", "from", "for", "about", "to", "of", "with", "mit",
        "an", "am", "um", "von", "für", "über", "zu", "bei", "mein", "meine", "meinen", "mir",
        "dans", "le", "la", "les", "de", "du", "des", "à", "au", "aux", "pour", "avec", "par", "mon", "ma", "mes", "moi",
        "il", "lo", "i", "gli", "di", "del", "della", "dei", "al", "alla", "con", "da", "mio", "mia", "mi",
        "في", "من", "عن", "إلى", "الى", "مع", "لي",
    ]

    struct DatePhraseRange {
        let start: Date
        let end: Date?
        let phrase: String
    }

    private static let dayAfterMarkers = ["послезавтра", "day after tomorrow", "übermorgen", "après-demain", "dopodomani", "بعد غد", "明後日", "后天", "後天"]
    private static let tomorrowMarkers = ["завтра", "tomorrow", "morgen", "demain", "domani", "غدا", "غداً", "明日", "明天"]
    private static let todayMarkers = ["сегодня", "today", "heute", "aujourd'hui", "aujourd’hui", "oggi", "اليوم", "今日", "今天"]
    private static let yesterdayMarkers = ["вчера", "yesterday", "gestern", "hier", "ieri", "أمس", "امس", "昨日", "昨天"]
    private static let currentWeekMarkers = [
        "на этой неделе", "за эту неделю", "на текущей неделе", "за текущую неделю",
        "this week", "diese woche", "in dieser woche", "cette semaine", "questa settimana",
        "هذا الأسبوع", "هذا الاسبوع", "今週", "本周", "本週", "这周", "這週",
    ]
    private static let previousWeekMarkers = [
        "на прошлой неделе", "за прошлую неделю", "last week", "letzte woche", "letzten woche",
        "semaine dernière", "la semaine dernière", "settimana scorsa", "la settimana scorsa",
        "الأسبوع الماضي", "الاسبوع الماضي", "先週", "上周", "上週",
    ]
    private static let rollingWeekMarkers = [
        "за последнюю неделю", "за последние 7 дней", "за последние семь дней", "за неделю",
        "past week", "last 7 days", "in the last 7 days", "past 7 days", "letzten 7 tage", "letzte 7 tage",
        "7 derniers jours", "derniers 7 jours", "ultimi 7 giorni", "آخر 7 أيام", "اخر 7 ايام",
        "過去7日間", "過去７日間", "最近7天", "最近七天", "过去7天", "過去7天",
    ]

    private static var allDateMarkers: [String] {
        dayAfterMarkers + tomorrowMarkers + todayMarkers + yesterdayMarkers
            + currentWeekMarkers + previousWeekMarkers + rollingWeekMarkers
    }

    static func dateRange(in text: String, now: Date = Date()) -> DatePhraseRange? {
        let lower = text.lowercased()
        let calendar = Calendar.current
        func match(_ markers: [String]) -> String? {
            markers.sorted(by: { $0.count > $1.count }).first(where: { lower.contains($0) })
        }
        if let phrase = match(currentWeekMarkers), let start = calendar.dateInterval(of: .weekOfYear, for: now)?.start {
            return DatePhraseRange(start: start, end: now, phrase: phrase)
        }
        if let phrase = match(previousWeekMarkers), let current = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
           let start = calendar.date(byAdding: .weekOfYear, value: -1, to: current),
           let end = calendar.date(byAdding: .day, value: -1, to: current)
        {
            return DatePhraseRange(start: start, end: end, phrase: phrase)
        }
        if let phrase = match(rollingWeekMarkers), let start = calendar.date(byAdding: .day, value: -6, to: now) {
            return DatePhraseRange(start: start, end: now, phrase: phrase)
        }
        let days = [(dayAfterMarkers, 2), (tomorrowMarkers, 1), (yesterdayMarkers, -1), (todayMarkers, 0)]
        for (markers, offset) in days {
            if let phrase = match(markers), let date = calendar.date(byAdding: .day, value: offset, to: now) {
                return DatePhraseRange(start: date, end: nil, phrase: phrase)
            }
        }
        return nil
    }

    private static func matchesDomain(_ source: SpotlightSource, in text: String) -> Bool {
        guard let markers = domainMarkers[source] else { return false }
        let lower = text.lowercased()
        if markers.contains(where: { ($0.contains(" ") || $0.contains("-")) && lower.contains($0) }) { return true }
        let tokens = words(in: text).map(\.word)
        return tokens.contains { token in
            markers.contains { marker in
                !marker.contains(" ") && !marker.contains("-")
                    && (token == marker || (marker.count >= 3 && token.hasPrefix(marker)))
            }
        }
    }

    static func personalQueryRequest(_ text: String, now: Date = Date()) -> SpotlightIntent? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let actionPrefixes = [
            "напомни", "напомнить", "создай", "создать", "добавь", "добавить", "сделай", "сделать", "запланируй",
            "remind ", "create ", "add ", "schedule ",
        ]
        guard !actionPrefixes.contains(where: { lower.hasPrefix($0) }) else { return nil }
        let isMail = matchesDomain(.mail, in: trimmed)
        let isCalendar = matchesDomain(.calendar, in: trimmed)
        guard isMail || isCalendar else { return nil }
        let countMarkers = [
            "сколько ", "how many ", "how much ", "wie viele ", "wie viel ", "combien ",
            "quanti ", "quante ", "quanto ", "quanta ", "كم ", "何件", "何人", "何個", "どれくらい", "どのくらい", "多少", "几个", "幾個",
        ]
        let countOnly = countMarkers.contains(where: { lower.contains($0) })
        let singularRecentMarkers = [
            "последнее", "последний", "последняя", "недавнее", "недавний", "недавняя",
            "latest", "last", "newest", "letzte", "letzten", "neueste", "neuesten",
            "dernier", "dernière", "ultimo", "ultima", "آخر", "أحدث", "اخر",
            "最新の", "最新", "最後の", "最後", "最后",
        ]
        let recentMarkers = singularRecentMarkers + [
            "последние", "последних", "недавние", "недавних", "recent", "kürzlich",
            "derniers", "dernières", "récents", "récentes", "ultimi", "ultime", "recenti", "最近の", "最近",
        ]
        let hasRecentMarker = recentMarkers.contains(where: { lower.contains($0) })
        let recentRange = hasRecentMarker ? lower.range(of: "[0-9]+", options: .regularExpression) : nil
        let recentNumber = recentRange.map { String(lower[$0]) }
        let defaultRecentLimit = singularRecentMarkers.contains(where: { lower.contains($0) }) ? 1 : 5
        let recentLimit = hasRecentMarker ? (recentNumber.flatMap(Int.init).flatMap { value in
            value > 0 ? min(value, SpotlightMailSource.detailFetchLimit) : nil
        } ?? defaultRecentLimit) : nil
        let phraseRange = dateRange(in: trimmed, now: now)
        let date = phraseRange?.start
        let endDate = phraseRange?.end
        let source: SpotlightSource = isMail ? .mail : .calendar
        let dateMarkers = allDateMarkers
        var queryInput = trimmed
        if let recentNumber, let range = queryInput.range(of: recentNumber) {
            queryInput.removeSubrange(range)
        }
        var query = SpotlightFormatting.collapseWhitespace(cleanedQuery(
            queryInput, source: source,
            removing: dateMarkers + (hasRecentMarker ? recentMarkers : [])
        ))
        let filterMarkers = ["от ", "from ", "von ", "de ", "da ", "来自", "來自", "から"]
        if countOnly, !filterMarkers.contains(where: { lower.contains($0) }) { query = "" }
        if isMail {
            return .mailSearch(
                query: query, date: date, endDate: endDate,
                countOnly: countOnly, limit: countOnly ? nil : recentLimit
            )
        }
        return .calendarSearch(query: query, date: date, endDate: endDate, countOnly: countOnly)
    }

    static func searchRequest(_ text: String) -> SearchRequest {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let source = domainPriority.first(where: { matchesDomain($0, in: trimmed) }) else {
            return SearchRequest(sources: nil, primarySource: nil, query: trimmed)
        }
        let sources: Set<SpotlightSource> = source == .calendar ? [.calendar, .reminders] : [source]
        return SearchRequest(
            sources: sources, primarySource: source,
            query: cleanedQuery(trimmed, source: source)
        )
    }

    static func cleanedQuery(_ text: String, source: SpotlightSource, removing extraMarkers: [String] = []) -> String {
        var query = text
        for prefix in questionPrefixes.sorted(by: { $0.count > $1.count }) where query.lowercased().hasPrefix(prefix) {
            query = String(query.dropFirst(prefix.count))
            break
        }
        for marker in extraMarkers.sorted(by: { $0.count > $1.count }) {
            query = query.replacingOccurrences(of: marker, with: " ", options: .caseInsensitive)
        }
        let markers = domainMarkers[source] ?? []
        for marker in markers where marker.contains(" ") || marker.contains("-") {
            query = query.replacingOccurrences(of: marker, with: " ", options: .caseInsensitive)
        }
        for token in words(in: query).reversed() {
            let remove = markers.contains { marker in
                !marker.contains(" ") && !marker.contains("-")
                    && (token.word == marker || (marker.count >= 3 && token.word.hasPrefix(marker)))
            }
            if remove { query.removeSubrange(token.range) }
        }
        var words = SpotlightFormatting.collapseWhitespace(query).split(separator: " ").map(String.init)
        while let first = words.first, connectors.contains(first.lowercased()) { words.removeFirst() }
        while let last = words.last, connectors.contains(last.lowercased()) { words.removeLast() }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "?")))
    }

    static func queryForms(_ text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokens = words(in: text).map(\.word).filter { $0.count > 1 }
        return ([trimmed] + tokens + searchForms(trimmed)).reduce(into: []) { result, form in
            if !form.isEmpty && !result.contains(form) { result.append(form) }
        }
    }

    static func searchForms(_ text: String) -> [String] {
        let tokens = words(in: text).map(\.word).filter { $0.count > 1 }
        let long = tokens.filter { $0.count > 2 }
        var result: [String] = []
        for token in (long.isEmpty ? tokens : long) {
            let stem = token.count >= 7 ? String(token.dropLast(2)) : token.count >= 5 ? String(token.dropLast()) : token
            for form in [token, latin(token), stem, latin(stem)] where !form.isEmpty && !result.contains(form) {
                result.append(form)
            }
        }
        return result
    }

    static func foldedSearchText(_ text: String) -> String {
        let plain = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .lowercased().replacingOccurrences(of: "ё", with: "е")
        return plain + " " + latin(plain)
    }

    private static func latin(_ value: String) -> String {
        value.map { latinByCharacter[$0] ?? String($0) }.joined()
    }

    static let latinByCharacter: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "g", "д": "d", "е": "e", "ж": "zh", "з": "z",
        "и": "i", "й": "y", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p",
        "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch",
        "ш": "sh", "щ": "shch", "ъ": "", "ы": "y", "ь": "", "э": "e", "ю": "yu", "я": "ya",
    ]

    static var latinMapJSON: String {
        let map = Dictionary(uniqueKeysWithValues: latinByCharacter.map { (String($0.key), $0.value) })
        return (try? String(data: JSONEncoder().encode(map), encoding: .utf8)) ?? "{}"
    }

    static func arithmeticExpression(_ text: String) -> String? {
        SpotlightInterpreter.mathExpression(text)
    }

    private static func words(in text: String) -> [(word: String, range: Range<String.Index>, index: Int)] {
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var result: [(String, Range<String.Index>, Int)] = []
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass) { _, range in
            let raw = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return true }
            let word = raw.lowercased().replacingOccurrences(of: "ё", with: "е")
            result.append((word, range, result.count))
            return true
        }
        return result
    }

}
