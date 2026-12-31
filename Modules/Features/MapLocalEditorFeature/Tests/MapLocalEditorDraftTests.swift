import CodeEditorUI
import Foundation
import ProxyEngine
import Testing
@testable import MapLocalEditorFeature

@MainActor
struct MapLocalEditorDraftTests {
  @Test
  func `new rule requires a URL`() {
    var draft = MapLocalEditorDraft(mode: .create())
    draft.responseSource = .inlineBody
    draft.responseBody = "{}"

    #expect(draft.urlValidationError == "URL is required")
    #expect(draft.isSaveDisabled)
  }

  @Test
  func `a new rule starts with an inline JSON body, and an empty one can be saved`() {
    var draft = MapLocalEditorDraft(mode: .create())
    #expect(draft.responseSource == .inlineBody)
    #expect(draft.inlineFormat == .json)
    #expect(draft.statusCode == "200")
    #expect(draft.responseContentTypeOverride == nil)

    draft.matchPattern = "*/orders"
    #expect(draft.saveBlockedReason == nil)
    draft.responseBody = #"{"orders": []}"#
    #expect(draft.resolvedResponseMetadata.contentType.contains("application/json"))
  }

  @Test
  func `a rule that is there already opens as it responds`() {
    let file = MapLocalRule(name: "File", matchPattern: "*/a", responseSource: .localFile, localPath: "/tmp/a.json")
    let text = MapLocalRule(name: "Text", matchPattern: "*/b", responseSource: .inlineBody, responseBody: "hello")
    for mode in [MapLocalEditorMode.create(prefill: file), .edit(file)] {
      let draft = MapLocalEditorDraft(mode: mode)
      #expect(draft.responseSource == .localFile)
      #expect(draft.inlineFormat == .text)
    }
    for mode in [MapLocalEditorMode.create(prefill: text), .edit(text)] {
      let draft = MapLocalEditorDraft(mode: mode)
      #expect(draft.responseSource == .inlineBody)
      #expect(draft.inlineFormat == .text)
    }
  }

  @Test
  func `editing a rule keeps its match limit`() {
    let rule = MapLocalRule(
      name: "Once",
      matchPattern: "*/login",
      responseSource: .inlineBody,
      responseBody: "{}",
      matchLimit: 1,
    )

    var draft = MapLocalEditorDraft(mode: .edit(rule))
    draft.responseBody = "{\"edited\":true}"

    #expect(draft.makeRule().matchLimit == 1)
    #expect(MapLocalEditorDraft(mode: .create()).makeRule().matchLimit == nil)
  }

  @Test
  func `the Applies menu gives the rule its match limit`() {
    var draft = MapLocalEditorDraft(mode: .create())
    #expect(draft.matchLimitChoice == .everyTime)

    draft.matchLimitChoice = .once
    #expect(draft.matchLimit == 1)

    draft.matchLimitChoice = .several
    #expect(draft.matchLimit == 2)
    draft.severalTimes = " 5 "
    #expect(draft.matchLimit == 5)
    #expect(draft.matchLimitValidationError == nil)

    for typed in ["5000", "1", "0", "", "many"] {
      draft.severalTimes = typed
      #expect(draft.matchLimitValidationError == "Enter a number of times from 2 to 999.")
      #expect(draft.isSaveDisabled)
    }

    draft.matchLimitChoice = .everyTime
    #expect(draft.matchLimitValidationError == nil)
    #expect(draft.makeRule().matchLimit == nil)
  }

  @Test
  func `a rule's match limit opens as the menu item it is`() {
    func draft(limit: Int?) -> MapLocalEditorDraft {
      MapLocalEditorDraft(mode: .edit(MapLocalRule(name: "Rule", matchPattern: "*/a", matchLimit: limit)))
    }

    #expect(draft(limit: nil).matchLimitChoice == .everyTime)
    #expect(draft(limit: 1).matchLimitChoice == .once)
    #expect(draft(limit: 1).severalTimes == "2")
    #expect(draft(limit: 7).matchLimitChoice == .several)
    #expect(draft(limit: 7).severalTimes == "7")
    #expect(draft(limit: 7).makeRule().matchLimit == 7)
  }

  @Test
  func `legacy empty pattern is made explicit while editing`() {
    let rule = MapLocalRule(
      name: "Legacy catch-all",
      matchPattern: nil,
      responseSource: .inlineBody,
      responseBody: "{}",
    )

    let draft = MapLocalEditorDraft(mode: .edit(rule))

    #expect(draft.matchPattern == "*")
    #expect(draft.usesCustomName)
    #expect(draft.effectiveName == "Legacy catch-all")
    #expect(draft.makeRule().matchPattern == "*")
  }

  @Test
  func `automatic name follows draft and custom name can be released`() {
    var draft = MapLocalEditorDraft(mode: .create())
    draft.matchPattern = "https://api.example.com/orders/*"
    draft.matchMethod = "GET"
    draft.responseSource = .inlineBody
    draft.responseBody = "{}"
    draft.inlineFormat = .json

    #expect(draft.effectiveName.contains("GET https://api.example.com/orders/*"))
    #expect(draft.effectiveName.contains("200 OK"))

    draft.setCustomName("Successful order")
    draft.statusCode = "201"
    #expect(draft.effectiveName == "Successful order")
    #expect(draft.summary.contains("201 Created"))

    draft.clearCustomName()
    #expect(!draft.usesCustomName)
    #expect(draft.effectiveName.contains("201 Created"))
  }

  @Test
  func `status and source validation block save`() {
    var draft = MapLocalEditorDraft(mode: .create())
    draft.matchPattern = "*"
    draft.responseSource = .localFile
    draft.statusCode = "600"

    #expect(draft.statusValidationError != nil)
    #expect(draft.responseValidationError == "Choose a local file")
    #expect(draft.isSaveDisabled)

    draft.statusCode = "204"
    draft.localPath = "/tmp/empty-response.txt"
    #expect(!draft.isSaveDisabled)
  }

  @Test
  func `explicit empty inline responses can be created and edited`() {
    var draft = MapLocalEditorDraft(mode: .create())
    draft.matchPattern = "*example.com/empty"
    draft.responseSource = .inlineBody
    draft.statusCode = "204"

    #expect(draft.responseValidationError == nil)
    #expect(!draft.isSaveDisabled)
    #expect(draft.makeRule().responseBody == "")
    #expect(draft.makeRule().hasValidResponseSource)
    #expect(!MapLocalEditorDraft(mode: .edit(draft.makeRule())).isSaveDisabled)
  }

  @Test
  func `invalid regex blocks save but invalid JSON remains savable`() {
    var draft = MapLocalEditorDraft(mode: .create())
    draft.matchPattern = "["
    draft.matchMode = .regex
    draft.responseSource = .inlineBody
    draft.responseBody = #"{"malformed": }"#
    draft.inlineFormat = .json

    #expect(draft.regexValidationError != nil)
    #expect(JSONBodyText.issue(in: draft.responseBody) != nil)
    #expect(draft.isSaveDisabled)

    draft.matchPattern = "orders/[0-9]+"
    #expect(draft.regexValidationError == nil)
    #expect(JSONBodyText.issue(in: draft.responseBody) != nil)
    #expect(!draft.isSaveDisabled)
  }
}
