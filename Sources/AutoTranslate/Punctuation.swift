import Foundation

/// Офлайн-пунктуация для русского текста по правилам (когда нет облака и Ollama).
/// Ставит запятые перед союзами и после обращений/вводных слов, заглавные буквы,
/// точку или вопросительный знак в конце. Нейросеть делает это лучше, это запасной вариант.
enum RuPunctuation {
    /// Слово → сколько слов предложения должно стоять перед ним, чтобы поставить запятую.
    static let commaBefore: [String: Int] = [
        "а": 1, "но": 1, "однако": 1, "зато": 1, "ведь": 1,
        "который": 1, "которая": 1, "которое": 1, "которые": 1, "которого": 1, "которой": 1,
        "которому": 1, "которым": 1, "которых": 1, "которую": 1, "которыми": 1,
        "что": 2, "чтобы": 1, "если": 1, "когда": 2, "где": 2, "куда": 2, "откуда": 2,
        "почему": 2, "зачем": 2, "хотя": 1, "поэтому": 1, "потому": 1, "будто": 1, "словно": 1,
        "пока": 3, "чем": 2, "давай": 2, "давайте": 2,
    ]
    /// После этих слов запятую не ставим («и что», «потому что», «не потому»).
    static let noCommaAfter: Set<String> = [
        "и", "или", "а", "но", "что", "потому", "так", "то", "не", "ни", "ли", "чем", "вот", "даже",
        "только", "именно", "лишь", "уже", "ещё", "еще", "почти", "тем", "до", "после", "с", "в", "на",
    ]
    /// Обращения и вводные слова в начале: «Привет, …», «Короче, …».
    static let intro: Set<String> = [
        "привет", "здравствуй", "здравствуйте", "салам", "хай", "здорово", "приветствую",
        "кстати", "конечно", "наверное", "короче", "кажется", "видимо", "слушай", "слушайте",
        "смотри", "смотрите", "ну", "да", "нет", "ладно", "окей", "ок", "извини", "извините",
        "спасибо", "блин", "честно", "в-общем", "во-первых", "во-вторых", "во-третьих", "брат", "бро",
    ]
    /// После вводного слова НЕ ставим запятую, если дальше идёт это («спасибо за помощь», «да ладно»).
    static let introNextBlock: Set<String> = [
        "большое", "огромное", "за", "вам", "тебе", "всем", "ладно", "уж", "и", "нет", "да",
    ]
    static let twoWordIntro: Set<String> = [
        "добрый день", "доброе утро", "добрый вечер", "доброй ночи", "спокойной ночи",
        "спасибо большое", "спасибо огромное", "в общем", "так что", "кстати говоря",
        "всем привет", "привет всем", "привет брат", "салам брат",
    ]
    static let questionWords: Set<String> = [
        "как", "что", "где", "когда", "почему", "зачем", "сколько", "кто", "какой", "какая",
        "какое", "какие", "каком", "какую", "куда", "откуда", "чей", "чья", "чьё", "чьи",
        "можно", "можешь", "можете", "сможешь", "сможете", "будешь", "будете", "есть", "разве",
        "неужели", "правда", "серьёзно", "серьезно", "ты", "вы",
    ]

    static func punctuate(_ text: String) -> String {
        guard TextUtil.containsCyrillic(text) else { return text }
        var t = text.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard !t.isEmpty else { return text }

        var sentenceStart = 0
        var i = 0
        while i < t.count {
            let w = bare(t[i])
            let pos = i - sentenceStart

            // Запятая перед союзом / союзным словом
            if pos > 0, !endsWithPunct(t[i - 1]), let need = commaBefore[w], pos >= need,
               !noCommaAfter.contains(bare(t[i - 1])) {
                t[i - 1] += ","
            }

            // Обращение или вводное слово в начале предложения
            if pos == 0, i + 1 < t.count, !endsWithPunct(t[i]) {
                let next = bare(t[i + 1])
                if twoWordIntro.contains(w + " " + next), i + 2 < t.count, !endsWithPunct(t[i + 1]),
                   !introNextBlock.contains(bare(t[i + 2])) {
                    t[i + 1] += ","
                    i += 1
                } else if intro.contains(w), !introNextBlock.contains(next),
                          !twoWordIntro.contains(w + " " + next) {
                    t[i] += ","
                }
            }

            if endsSentence(t[i]) { sentenceStart = i + 1 }
            i += 1
        }

        // Заглавные буквы в начале каждого предложения
        var capNext = true
        for k in t.indices {
            if capNext { t[k] = capitalizeFirstLetter(t[k]) }
            capNext = endsSentence(t[k])
        }

        // Знак в конце последнего предложения
        if let last = t.last, !endsSentence(last), !endsWithSmiley(last) {
            var l = last
            while let c = l.last, ",;:—-".contains(c) { l.removeLast() }
            let tail = Array(t[sentenceStart...])
            if tail.count >= 2 || isQuestion(tail) {
                l += isQuestion(tail) ? "?" : "."
            }
            t[t.count - 1] = l
        }
        return t.joined(separator: " ")
    }

    private static func isQuestion(_ tokens: [String]) -> Bool {
        // пропускаем обращения в начале («Привет, как дела»)
        var words = tokens
        while let f = words.first, f.hasSuffix(","), words.count > 1 { words.removeFirst() }
        let bareWords = words.map(bare)
        if bareWords.contains("ли") || bareWords.contains("разве") || bareWords.contains("неужели") { return true }
        guard let first = bareWords.first else { return false }
        if first == "ты" || first == "вы" {           // «ты где», «вы придёте» — только с вопросительным 2-м словом
            return bareWords.count > 1 && questionWords.contains(bareWords[1]) && bareWords[1] != "ты" && bareWords[1] != "вы"
        }
        return bareWords.prefix(2).contains { questionWords.contains($0) && $0 != "ты" && $0 != "вы" }
    }

    private static func bare(_ s: String) -> String {
        s.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
    }

    private static func endsWithPunct(_ s: String) -> Bool {
        guard let c = s.last else { return false }
        return ",.!?:;…—-".contains(c)
    }

    private static func endsSentence(_ s: String) -> Bool {
        guard let c = s.last else { return false }
        return ".!?…".contains(c)
    }

    private static func endsWithSmiley(_ s: String) -> Bool {
        guard let c = s.last else { return false }
        if ")(".contains(c) { return true }
        return c.unicodeScalars.contains { $0.properties.isEmojiPresentation || ($0.properties.isEmoji && $0.value > 0x2000) }
    }

    private static func capitalizeFirstLetter(_ s: String) -> String {
        guard let idx = s.firstIndex(where: { $0.isLetter }) else { return s }
        let ch = s[idx]
        guard ch.isLowercase else { return s }
        return s.replacingCharacters(in: idx...idx, with: ch.uppercased())
    }
}
