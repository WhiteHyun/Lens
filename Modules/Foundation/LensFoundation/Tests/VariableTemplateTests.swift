import Foundation
import Testing
@testable import LensFoundation

struct VariableTemplateTests {
  @Test
  func `tokens are the pieces sending replaces`() {
    let text = "{{baseUrl}}/users/{{ userId }}/a"
    let tokens = RequestVariables.variableTokens(in: text)
    #expect(tokens.map(\.name) == ["baseUrl", "userId"])
    #expect(tokens.map { (text as NSString).substring(with: $0.range) } == ["{{baseUrl}}", "{{ userId }}"])
    #expect(RequestVariables.substitute(text, values: ["baseUrl": "", "userId": ""]) == "/users//a")
  }

  @Test
  func `what sending leaves alone is no token`() {
    #expect(RequestVariables.variableTokens(in: "{{a b}} {{}} {{token").isEmpty)
    #expect(RequestVariables.variableTokens(in: "no braces").isEmpty)
  }

  @Test
  func `a token inside extra braces starts one brace later`() {
    let tokens = RequestVariables.variableTokens(in: "{{{token}}}")
    #expect(tokens == [VariableToken(name: "token", range: NSRange(location: 1, length: 9))])
  }

  @Test
  func `ranges count in UTF-16 units`() {
    let text = "한글 😀 {{토큰}}"
    let tokens = RequestVariables.variableTokens(in: text)
    #expect(tokens.count == 1)
    #expect((text as NSString).substring(with: tokens[0].range) == "{{토큰}}")
  }

  @Test
  func `the list is up after an open pair of braces`() {
    #expect(VariableCompletion.context(in: "Bearer {{", cursor: 9) == .init(openLocation: 7, typed: "", cursor: 9))
    #expect(VariableCompletion.context(in: "Bearer {{to", cursor: 11) == .init(openLocation: 7, typed: "to", cursor: 11))
  }

  @Test
  func `braces closed after the cursor still count`() {
    #expect(VariableCompletion.context(in: "{{to}}", cursor: 4) == .init(openLocation: 0, typed: "to", cursor: 4))
    #expect(VariableCompletion.context(in: "{{}}", cursor: 2) == .init(openLocation: 0, typed: "", cursor: 2))
  }

  @Test
  func `no list without braces, past the name, or inside it`() {
    #expect(VariableCompletion.context(in: "Bearer to", cursor: 9) == nil)
    #expect(VariableCompletion.context(in: "{to", cursor: 3) == nil)
    #expect(VariableCompletion.context(in: "{{to ", cursor: 5) == nil)
    #expect(VariableCompletion.context(in: "{{a b", cursor: 5) == nil)
    #expect(VariableCompletion.context(in: "{{token}}", cursor: 9) == nil)
    #expect(VariableCompletion.context(in: "{{token}}", cursor: 4) == nil)
    #expect(VariableCompletion.context(in: "{", cursor: 1) == nil)
    #expect(VariableCompletion.context(in: "{{", cursor: 5) == nil)
  }

  @Test
  func `names in other scripts are typed names too`() {
    #expect(VariableCompletion.context(in: "{{토", cursor: 3)?.typed == "토")
  }

  private let candidates = [
    VariableCandidate(name: "userToken", layer: .shared),
    VariableCandidate(name: "tokenExpiry", layer: .shared),
    VariableCandidate(name: "Token", layer: .environment("Staging")),
    VariableCandidate(name: "baseUrl", layer: nil),
  ]

  @Test
  func `nothing typed lists every name in order`() {
    #expect(
      VariableCompletion.matches(for: "", among: candidates).map(\.name)
        == ["baseUrl", "Token", "tokenExpiry", "userToken"]
    )
  }

  @Test
  func `names that start with what is typed come before names that hold it`() {
    #expect(
      VariableCompletion.matches(for: "to", among: candidates).map(\.name) == ["Token", "tokenExpiry", "userToken"]
    )
    #expect(VariableCompletion.matches(for: "zz", among: candidates).isEmpty)
  }

  @Test
  func `picking writes the whole token`() throws {
    let text = "Bearer {{to"
    let context = try #require(VariableCompletion.context(in: text, cursor: 11))
    let insertion = VariableCompletion.insertion(of: "token", for: context, in: text)
    #expect(insertion.range == NSRange(location: 7, length: 4))
    #expect(insertion.text == "{{token}}")
    #expect(insertion.cursor == 16)
  }

  @Test
  func `braces already after the cursor are kept`() throws {
    let text = "{{to}} rest"
    let context = try #require(VariableCompletion.context(in: text, cursor: 4))
    let insertion = VariableCompletion.insertion(of: "token", for: context, in: text)
    #expect(insertion.text == "{{token")
    let written = (text as NSString).replacingCharacters(in: insertion.range, with: insertion.text)
    #expect(written == "{{token}} rest")
    #expect(insertion.cursor == 9)
  }

  @Test
  func `candidates are the names with a value and the ones waiting for one`() {
    let variables = TemplateVariables(
      environmentName: "Staging",
      layers: ["token": .environment("Staging"), "userId": .shared],
      pending: ["token", "session"],
    )
    #expect(variables.layer(of: "token") == .environment("Staging"))
    #expect(variables.layer(of: "session") == nil)
    let names = VariableCompletion.matches(for: "", among: variables.candidates)
    #expect(names == [
      VariableCandidate(name: "session", layer: nil),
      VariableCandidate(name: "token", layer: .environment("Staging")),
      VariableCandidate(name: "userId", layer: .shared),
    ])
  }
}
