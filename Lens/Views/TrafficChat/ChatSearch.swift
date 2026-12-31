import Foundation
import ProxyEngine
import TransactionDetailUI

nonisolated struct ChatSearch: Equatable, Sendable {
  enum Term: Hashable, Sendable {
    case text(String)
    case field(name: String, value: String)
  }

  var terms: [Term] = []
  var method: String?
  var status: ClosedRange<Int>?

  static let maxTerms = 6

  var isEmpty: Bool {
    terms.isEmpty && method == nil && status == nil
  }

  var labels: [String] {
    let status = status.map { $0.count == 1 ? "HTTP \($0.lowerBound)" : "HTTP \($0.lowerBound / 100)xx" }
    return [method, status].compactMap(\.self) + terms.map(\.label)
  }
}

nonisolated extension ChatSearch.Term {
  var label: String {
    switch self {
    case let .text(text): text
    case let .field(name, value): "\(name): \(value)"
    }
  }

  var isText: Bool {
    if case .text = self {
      return true
    }
    return false
  }

  var condition: TrafficSearchCondition {
    TrafficSearchCondition(
      property: .body,
      operator: isText ? .contains : .matchesRegex,
      value: bodyTerm.value,
    )
  }

  var bodyTerm: BodySearchTerm {
    switch self {
    case let .text(text):
      return BodySearchTerm(kind: .contains, value: text)
    case let .field(name, value):
      let key = NSRegularExpression.escapedPattern(for: name)
      let escaped = NSRegularExpression.escapedPattern(for: value)
      let pattern =
        switch value {
        case "null", "true", "false": escaped
        case _ where Double(value) != nil: "\"?\(escaped)\"?"
        default: "\"\(escaped)\""
        }
      return BodySearchTerm(kind: .regex, value: "\"\(key)\"\\s*:\\s*\(pattern)(?=[\\s,}\\]]|$)")
    }
  }

  func isIn(_ url: URL) -> Bool {
    guard case let .text(text) = self else { return false }
    let host = url.host() ?? ""
    let ports = [""] + (url.port.map { [":\($0)"] } ?? [])
    return ports.contains { port in
      (host + port + url.path(percentEncoded: false)).range(of: text, options: .caseInsensitive) != nil
    }
  }
}

nonisolated enum ChatQuestion: Equatable {
  case find(ChatSearch)
  case unclear
  case other

  init(_ question: String, previous: ChatSearch? = nil, answersUnclear: Bool = false) {
    let text = question.precomposedStringWithCanonicalMapping
    let reading = ChatQuestionReader(text)
    let locates = text.contains(pattern: Self.locating)
    guard locates || answersUnclear || text.contains(pattern: Self.asking) else {
      self = .other
      return
    }
    if reading.isAnalysis || reading.isGeneral, !reading.isExact {
      self = .other
    } else if !reading.search.isEmpty, locates || answersUnclear || reading.isNamed {
      self = reading.isNegated ? .unclear : .find(reading.search)
    } else if !locates || Self.isAboutErrors(text) {
      self = .other
    } else if reading.isNegated {
      self = .unclear
    } else {
      self = previous.map(ChatQuestion.find) ?? .unclear
    }
  }

  static func isAboutErrors(_ question: String) -> Bool {
    question.precomposedStringWithCanonicalMapping
      .contains(
        pattern: #"error|fail|wrong|problem|issue|broken|에러|오류|실패|문제|이상(한|해|하)|잘못|안\s*(돼|되|됐|됨)|(?<![0-9])[45]([0-9]{2}|xx)(?![0-9])"#
      )
  }

  private static let locating =
    #"어디(?!서|로|에서|부터|까지)|어딨|찾아|찾을|찾고|찾는|찾기|\bwhere\b(?!\s+(do|does|did|should)\b)|\bfind\b|\blook(ing)?\s+for\b|\bsearch\s+for\b"#

  private static let asking =
    #"(요청|응답|트래픽|호출|건|거|것|게|곳)\S{0,3}\s*(\S+\s+){0,2}(있|없|뭐|뭔|뭘|무엇|어느|보여)|(어느|어떤|무슨)\s*(요청|응답|트래픽|호출)|몇\s*(건|개)|검색해|\b(which|what|any|show\s+me|how\s+many|is\s+there|are\s+there)\b.*\b(request|response|traffic|call)s?\b"#
}

private nonisolated struct ChatQuestionReader {
  private(set) var search: ChatSearch = .init()
  private(set) var isExact = false
  private(set) var isNamed = false
  private(set) var isNegated = false
  private(set) var isAnalysis = false

  var isGeneral: Bool {
    search.method == nil && search.status == nil && !search.terms.isEmpty && search.terms.allSatisfy { term in
      guard case let .text(text) = term else { return false }
      return text.contains(pattern: Self.general)
    }
  }

  init(_ question: String) {
    var rest = question as NSString
    rest = rest.replacingMatches(of: Self.address) { groups in
      isNamed = true
      add(.text(Self.route(of: groups[0])))
      return true
    }
    for pattern in Self.fieldPatterns {
      rest = rest.replacingMatches(of: pattern) { add(field: $0[0], value: $0[1]) }
    }
    rest = rest.replacingMatches(of: Self.quoted) { groups in
      isExact = true
      add(.text(groups[0].trimmingCharacters(in: .whitespaces)))
      return true
    }
    isNegated = (rest as String).contains(pattern: Self.negation)
    let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",?!;()[]{}<>\"'`“”‘’「」"))
    let words = (rest as String).components(separatedBy: separators)
      .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".:~…")) }
      .filter { !$0.isEmpty }
    let counts = (rest as String).contains(pattern: Self.countingInEnglish)
    for (index, word) in words.enumerated() {
      let next = index + 1 < words.count ? words[index + 1] : ""
      let isAdded = add(word: word, after: index > 0 ? words[index - 1] : "", before: next)
      if isAdded, !word.contains(pattern: Self.modifier) {
        isNamed = isNamed || next.contains(pattern: Self.requestInKorean)
          || counts && next.contains(pattern: Self.requestInEnglish)
      }
    }
    isNamed = isNamed || isExact || search.method != nil || search.status != nil
      || (rest as String).contains(pattern: Self.having)
  }

  private mutating func add(_ term: ChatSearch.Term) {
    guard !term.label.isEmpty, !search.terms.contains(term), search.terms.count < ChatSearch.maxTerms else { return }
    search.terms.append(term)
  }

  private mutating func add(field name: String, value: String) -> Bool {
    if ["status", "status_code", "statuscode"].contains(name.lowercased()), let status = Self.statusCode(value) {
      search.status = status
      return true
    }
    guard !name.contains(pattern: Self.askingNames) else { return false }
    let literal = value.lowercased()
    isExact = true
    add(.field(name: name, value: literal == "nil" ? "null" : ["null", "true", "false"].contains(literal) ? literal : value))
    return true
  }

  private mutating func add(word: String, after previous: String, before next: String) -> Bool {
    let stems = Self.stems(of: word)
    if let method = Self.method(stems, before: next) {
      search.method = method
      return false
    }
    if stems.contains(where: Self.isAnalysis), next.lowercased() != "many" {
      isAnalysis = true
      return false
    }
    guard !stems.contains(where: Self.isAsking) else { return false }
    let stem = stems.last { $0.count > 1 } ?? word
    if let status = Self.statusClass(stem) {
      search.status = status
      return false
    }
    guard !stem.contains(pattern: #"^[0-9]+(건|개|번|회|가지|곳|초|분|ms)$"#) else { return false }
    if let status = Self.statusCode(stem), Self.isStatus(after: previous, before: next) {
      search.status = status
      return false
    }
    guard stem.count > 1 || !stem.allSatisfy(\.isASCII) else { return false }
    add(.text(stem.contains("/") ? Self.route(of: stem) : stem))
    return true
  }

  private static func stems(of word: String) -> [String] {
    guard
      !word.contains(pattern: wholeWords),
      let particle = particles.first(where: { word.hasSuffix($0) && word.count > $0.count })
    else { return [word] }
    return [word, String(word.dropLast(particle.count))]
  }

  private static func method(_ stems: [String], before next: String) -> String? {
    if let method = stems.first(where: methods.contains) {
      return method
    }
    guard let method = stems.map({ $0.uppercased() }).first(where: methods.contains) else { return nil }
    if next.contains(pattern: "^(요청|호출)") {
      return method
    }
    return method != "GET" && next.contains(pattern: "^(requests?|calls?)$") ? method : nil
  }

  private static func statusCode(_ text: String) -> ClosedRange<Int>? {
    guard text.contains(pattern: "^[1-5][0-9]{2}$"), let code = Int(text) else { return nil }
    return code ... code
  }

  private static func statusClass(_ text: String) -> ClosedRange<Int>? {
    guard text.contains(pattern: "^[1-5](xx|00번?대|00s)$"), let first = text.first?.wholeNumberValue else { return nil }
    return first * 100 ... first * 100 + 99
  }

  private static func isStatus(after previous: String, before next: String) -> Bool {
    let stems = stems(of: previous)
    if stems.contains(where: { $0.contains(pattern: statusNames) }) {
      return true
    }
    let namesAnother = stems.contains { $0.contains(pattern: numberNames) }
      || previous.contains(pattern: #"\p{Hangul}(이|가|은|는|을|를)$"#) && stems.count > 1
    guard !namesAnother else { return false }
    return previous.isEmpty || stems.contains(where: isAsking) || next.contains(pattern: statusFollowers)
  }

  private static func route(of address: String) -> String {
    let scheme = address.range(of: "://").map { address[$0.upperBound...] } ?? address[...]
    var route = String(scheme.prefix { $0 != "?" && $0 != "#" }).trimmingCharacters(in: CharacterSet(charactersIn: ".,:;!)"))
    route = route.removingPercentEncoding ?? route
    return route.count > 1 && route.hasSuffix("/") ? String(route.dropLast()) : route
  }

  private static func isAnalysis(_ word: String) -> Bool {
    word.contains(pattern: analysis)
  }

  private static func isAsking(_ word: String) -> Bool {
    let word = word.lowercased()
    return askingWords.contains(word) || word.contains(pattern: askingVerbs)
  }

  private static let fieldPatterns: [String] = {
    let name = #"(?<![\w./-])[`"'“‘]?([A-Za-z_][\w-]*(?:\.[\w-]+)*)[`"'”’]?"#
    let end = #"(?![\w./-]*[A-Za-z0-9_])(?:\s?(?:인|일|이고|이면|이며|인데)(?=\s|$))?"#
    let literal = #"[`"'“‘]?(null|nil|true|false|-?[0-9]+(?:\.[0-9]+)?)[`"'”’]?"# + end
    let isKorean = #"\s*(?:의\s*)?(?:값|필드\s*값|필드)?(?:이|가|은|는)\s+"#
    let isEnglish = #"(?:\s+(?:is|equals|equal\s+to|set\s+to)\s+|\s*={1,3}\s*|\s*:\s+)"#
    return [
      name + isKorean + literal,
      name + isEnglish + literal,
      name + #"\s*:?\s*"# + #"[`"'“‘]?(null|nil|true|false)[`"'”’]?"# + end,
      name + "(?:\(isKorean)|\(isEnglish))" + #"["“'‘]([^"”'’]+)["”'’]"#,
      name + isKorean + #"([^\s"'“”]+?)(?:인|이고|이면|이며|인데)(?=\s|$)"#,
      name + #"={1,3}([\w-]+)"#,
    ]
  }()

  private static let address: String = {
    let rest = #"[^\s\p{Hangul}"'“”‘’`<>]"#
    let host = #"(?:localhost|[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)"#
    return #"(?<![\w./:-])((?:https?|wss?)://\#(rest)+|\#(host):[0-9]{2,5}(?![0-9A-Za-z_])\#(rest)*|[A-Za-z0-9._-]*/\#(rest)*\?\#(rest)*=\#(rest)*)"#
      + "(?:(?:\(particles.joined(separator: "|")))(?!\\p{Hangul}))?"
  }()

  private static let quoted = #"(?<![\w])(?:"([^"]+)"|“([^”]+)”|'([^']+)'|‘([^’]+)’|`([^`]+)`|「([^」]+)」)"#

  private static let methods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD", "OPTIONS"]

  private static let particles = [
    "이라는",
    "이라고",
    "에서는",
    "에서도",
    "에서",
    "에게",
    "한테",
    "으로",
    "이란",
    "이나",
    "까지",
    "부터",
    "처럼",
    "하고",
    "에는",
    "에도",
    "라는",
    "라고",
    "인데",
    "이고",
    "이야",
    "이지",
    "이랑",
    "은",
    "는",
    "이",
    "가",
    "을",
    "를",
    "의",
    "에",
    "도",
    "와",
    "과",
    "로",
    "랑",
    "만",
    "인",
    "난",
  ]

  private static let analysis =
    #"^(느리|느린|느려|빠르|빠른|반복|중복|지연|평균|중앙값|비교|분석|설명|모킹|멈|중지|재개|이유|어떻게|중단점|slow|fast|repeat|duplicat|n\+1|p95|p50|median|average|latency|compar|analy|explain|mean|mock|pause|resume|breakpoint|largest|biggest|longest)|^(왜|큰|작은|오래|why|how)$"#

  private static let negation =
    #"없는|없이|아닌|않|말고|빼고|제외|(?<!\S)안\s*(들|있|나오|나온|포함|담|보이|보낸|온|왔|된|되)|\b(not|without|except|excluding)\b|\b(with|has|have|having|is|are|contains?)\s+no\b|n['’]t\b"#

  private static let askingNames =
    #"^(requests?|responses?|traffic|calls?|body|which|what|that|this|it|there|where|who|and|or|with|has|is|are|was|were|be|not|no|https?|p[0-9]+)$"#

  private static let having =
    #"들어|포함|담긴|담겨|나오는|나온|내려온|돌아온|\S(이|가)\s+(있는|없는|든)|\b(requests?|responses?|traffic|calls?|body|bodies)\b.*\b(contain(s|ing)?|includ(es?|ing)|mention(s|ing)?|return(s|ed|ing)?|has|have|having|with)\s+(?!(been|to|this|that|these|those|it|them)\b)\w"#

  private static let countingInEnglish = #"\bshow\s+me\b|\bhow\s+many\b"#
  private static let requestInKorean = "^(요청|응답|트래픽|호출)"
  private static let requestInEnglish = "^(requests?|responses?|calls?)$"

  private static let modifier = "(한|된|는|은|던|할|될|낸|ed|ing)$|^(큰|긴|새로운|무거운)$"

  private static let general =
    #"^((문제|이상|시간)(야|점|한|해|인가|인지|일까)?|잘못\S*|성능|정상|많이|많은|너무|자주|넘게|걸린|wrong|problems?|issues?|broken|unusual|strange|weird|odd|large|big|huge|small|heavy|time|timed|out|spent|speed|performance|happen(s|ed|ing)?)$"#

  private static let wholeWords =
    "(로그인|디자인|라인|할인|승인|확인|개인|본인|고양이|어린이|페이|나이|차이|길이|높이|깊이|평가|추가|단가|정가|원가|국가|결과|효과|초과|경로|문의|회의|강의|동의)$"

  private static let statusNames = "^(상태|코드|에러|오류|응답|요청|결과|http|status|code|errors?|responses?|requests?)$"
  private static let numberNames = "번호$|^(값|필드|키|가격|금액|수량|개수|order|id|no|number|user|item|value|price|amount|count|total)$"
  private static let statusFollowers = "^(에러|오류|실패|응답|요청|트래픽|호출|상태|errors?|status|responses?|requests?|failures?)"

  private static let askingVerbs =
    #"^(있|없|찾|보여|보낸|보이는|알려|어디|어딨|어느|어떤|무슨|무엇|뭐|뭔|뭘|몇|들어|포함|담긴|나오|나온|돌아온|내려온|해당|검색|궁금|싶|주세요|줄래|줘|해줘|가진|아니)"#

  private static let askingWords: Set<String> = [
    "요청",
    "응답",
    "트래픽",
    "본문",
    "바디",
    "값",
    "필드",
    "키",
    "글",
    "건",
    "항목",
    "데이터",
    "기록",
    "목록",
    "캡처",
    "호출",
    "통신",
    "원인",
    "에러",
    "오류",
    "실패",
    "실패한",
    "상태",
    "코드",
    "중",
    "그",
    "이",
    "저",
    "그거",
    "이거",
    "저거",
    "거",
    "것",
    "게",
    "그게",
    "이게",
    "곳",
    "난",
    "나는",
    "받은",
    "된",
    "되는",
    "한",
    "하는",
    "관련",
    "관련된",
    "좀",
    "혹시",
    "지금",
    "방금",
    "아까",
    "최근",
    "가장",
    "제일",
    "모든",
    "모두",
    "전부",
    "다",
    "서버",
    "안",
    "안에",
    "속",
    "특정",
    "수",
    "해",
    "때",
    "더",
    "또",
    "잘",
    "줄",
    "할",
    "볼",
    "봐",
    "총",
    "긴",
    "전체",
    "오늘",
    "마지막",
    "이번",
    "달",
    "온",
    "대한",
    "부탁해",
    "확인해",
    "json",
    "api",
    "http",
    "https",
    "lens",
    "a",
    "an",
    "the",
    "is",
    "are",
    "was",
    "were",
    "be",
    "been",
    "has",
    "have",
    "had",
    "having",
    "with",
    "in",
    "on",
    "at",
    "of",
    "for",
    "to",
    "from",
    "by",
    "and",
    "or",
    "that",
    "this",
    "those",
    "these",
    "it",
    "its",
    "there",
    "one",
    "ones",
    "any",
    "all",
    "some",
    "i",
    "me",
    "my",
    "we",
    "you",
    "your",
    "do",
    "does",
    "did",
    "can",
    "could",
    "please",
    "request",
    "requests",
    "response",
    "responses",
    "traffic",
    "call",
    "calls",
    "body",
    "bodies",
    "item",
    "items",
    "field",
    "fields",
    "value",
    "values",
    "find",
    "where",
    "where's",
    "which",
    "what",
    "what's",
    "who",
    "how",
    "show",
    "list",
    "search",
    "look",
    "looking",
    "contain",
    "contains",
    "containing",
    "include",
    "includes",
    "including",
    "return",
    "returns",
    "returned",
    "returning",
    "sent",
    "got",
    "get",
    "gets",
    "captured",
    "capture",
    "error",
    "errors",
    "failed",
    "status",
    "code",
    "located",
    "many",
    "s",
    "actually",
    "no",
    "ok",
    "should",
    "would",
    "recent",
    "latest",
    "last",
    "now",
    "today",
    "about",
  ]
}

extension String {
  fileprivate nonisolated func contains(pattern: String) -> Bool {
    range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
  }
}

extension NSString {
  fileprivate nonisolated func replacingMatches(of pattern: String, take: ([String]) -> Bool) -> NSString {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return self }
    let result = NSMutableString(string: self)
    for match in regex.matches(in: self as String, range: NSRange(location: 0, length: length)) {
      let groups = (1 ..< match.numberOfRanges).map { match.range(at: $0) }.filter { $0.location != NSNotFound }
      if take(groups.map(substring(with:))) {
        result.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
      }
    }
    return result
  }
}
