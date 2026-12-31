import Testing
@testable import ProxyEngine

struct FilterQueryLanguageTests {
  private func expectRoundTrip(_ rules: [FilterRule], _ comment: Comment) {
    let restored = FilterQueryLanguage.parse(FilterQueryLanguage.serialize(rules))
    #expect(restored.count == rules.count, comment)
    for (original, parsed) in zip(rules, restored) {
      #expect(original.property == parsed.property, comment)
      #expect(original.operator == parsed.operator, comment)
      #expect(original.value == parsed.value, comment)
    }
    for index in rules.indices.dropLast() {
      #expect(rules[index].combinator == restored[index].combinator, comment)
    }
  }

  @Test
  func `header and body properties round-trip under every string operator`() {
    let properties: [FilterProperty] = [.requestHeader, .responseHeader, .header, .requestBody, .responseBody, .body]
    for property in properties {
      for op in FilterOperator.availableOperators(for: .string) {
        expectRoundTrip(
          [FilterRule(property: property, operator: op, value: "x-request-id: 42")],
          "\(property.rawValue) \(op.rawValue)",
        )
      }
    }
  }

  @Test
  func `resp-header and req-body are not read as header and body`() {
    let rules = FilterQueryLanguage.parse("resp-header:set-cookie req-header~bearer header^x- req-body~a resp-body~b body~c")

    #expect(rules.map(\.property) == [.responseHeader, .requestHeader, .header, .requestBody, .responseBody, .body])
    #expect(rules.map(\.operator) == [.is, .contains, .startsWith, .contains, .contains, .contains])
  }

  @Test
  func `the regular expression symbols win over equals and not`() {
    let rules = FilterQueryLanguage.parse("url=~^https status=404 host!=~cdn host!~cdn host!:cdn")

    #expect(rules.map(\.operator) == [.matchesRegex, .equals, .doesNotMatchRegex, .doesNotContain, .isNot])
    #expect(rules.map(\.value) == ["^https", "404", "cdn", "cdn", "cdn"])
  }

  @Test
  func `a quoted pattern doubles its backslashes and a bare one keeps them`() {
    let quoted = FilterQueryLanguage.parse(#"req-body=~"\"amount\":\\s*0\\b""#)
    let bare = FilterQueryLanguage.parse(#"url=~/v[0-9]+/users/\d+$"#)

    #expect(quoted.first?.value == #""amount":\s*0\b"#)
    #expect(bare.first?.value == #"/v[0-9]+/users/\d+$"#)
    expectRoundTrip(quoted, "quoted pattern")
    expectRoundTrip(bare, "bare pattern")
  }

  @Test
  func `strict parsing accepts the new properties`() throws {
    let rules = try FilterQueryLanguage.parseStrict(#"resp-body~error_code AND resp-header!:set-cookie"#)

    #expect(rules.count == 2)
    #expect(rules[1].property == .responseHeader)
    #expect(rules[1].operator == .isNot)
  }

  @Test
  func `every string operator round-trips`() {
    for op in FilterOperator.availableOperators(for: .string) {
      expectRoundTrip([FilterRule(property: .host, operator: op, value: "api.lens.dev")], "string op \(op.rawValue)")
    }
  }

  @Test
  func `every numeric operator round-trips`() {
    for op in FilterOperator.availableOperators(for: .numeric) {
      expectRoundTrip([FilterRule(property: .duration, operator: op, value: "500")], "numeric op \(op.rawValue)")
    }
  }

  @Test
  func `boolean true and false round-trip`() {
    expectRoundTrip([FilterRule(property: .isWebSocket, operator: .isTrue)], "is-ws true")
    expectRoundTrip([FilterRule(property: .isHTTPS, operator: .isFalse)], "is-https false")
  }

  @Test
  func `every property round-trips with a type-valid operator`() {
    for property in FilterProperty.allCases {
      let op = FilterOperator.availableOperators(for: property.propertyType)[0]
      let value = property.propertyType == .boolean ? "" : "x"
      expectRoundTrip([FilterRule(property: property, operator: op, value: value)], "property \(property.rawValue)")
    }
  }

  @Test
  func `values with spaces, quotes, and reserved words survive quoting`() {
    let tricky = ["api v2", "a AND b", "OR", "", "say \"hi\"", "back\\slash", "  pad  ", "한글 호스트"]
    for value in tricky {
      expectRoundTrip([FilterRule(property: .path, operator: .contains, value: value)], "value <\(value)>")
    }
  }

  @Test
  func `multi-rule queries preserve non-terminal combinators`() {
    let rules = [
      FilterRule(property: .status, operator: .is, value: "500", combinator: .and),
      FilterRule(property: .method, operator: .is, value: "POST", combinator: .or),
      FilterRule(property: .duration, operator: .greaterThan, value: "500", combinator: .and),
      FilterRule(property: .isWebSocket, operator: .isFalse),
    ]
    expectRoundTrip(rules, "mixed AND/OR with a trailing boolean")
  }

  @Test
  func `parses the human-typed shorthand from the spec`() {
    let rules = FilterQueryLanguage.parse("status:500 AND method:POST AND duration>0.5")
    #expect(rules.count == 3)
    #expect(rules[0].property == .status)
    #expect(rules[0].operator == .is)
    #expect(rules[0].value == "500")
    #expect(rules[1].property == .method)
    #expect(rules[1].value == "POST")
    #expect(rules[2].property == .duration)
    #expect(rules[2].operator == .greaterThan)
    #expect(rules[2].value == "0.5")
  }

  @Test
  func `status round-trips numeric range operators`() {
    expectRoundTrip([FilterRule(property: .status, operator: .greaterThanOrEqual, value: "400")], "status>=400")
    let parsed = FilterQueryLanguage.parse("status>=400")
    #expect(parsed.first?.operator == .greaterThanOrEqual)
    #expect(parsed.first?.value == "400")
  }

  @Test
  func `a bare boolean key parses as isTrue and negation as isFalse`() {
    #expect(FilterQueryLanguage.parse("is-ws").first?.operator == .isTrue)
    #expect(FilterQueryLanguage.parse("!is-https").first?.operator == .isFalse)
  }

  @Test
  func `serialize emits the expected compact form`() {
    let rule = FilterRule(property: .status, operator: .is, value: "500")
    #expect(FilterQueryLanguage.serialize([rule]) == "status:500")
    #expect(FilterQueryLanguage.serialize([FilterRule(property: .isWebSocket, operator: .isTrue)]) == "is-ws")
    #expect(FilterQueryLanguage.serialize([FilterRule(property: .host, operator: .contains, value: "a b")]) == "host~\"a b\"")
  }

  @Test
  func `strict parse reports every unrecognized token`() {
    #expect(throws: FilterQueryLanguage.StrictParseError(unrecognizedTokens: ["stauts:500", "AND"])) {
      try FilterQueryLanguage.parseStrict("stauts:500 method:GET AND")
    }
  }

  @Test
  func `strict parse returns rules for a valid query`() throws {
    let rules = try FilterQueryLanguage.parseStrict("status>=500 OR host~api")

    #expect(rules.map(\.property) == [.status, .host])
    #expect(rules.map(\.operator) == [.greaterThanOrEqual, .contains])
    #expect(rules.map(\.value) == ["500", "api"])
    #expect(rules[0].combinator == .or)
  }
}
