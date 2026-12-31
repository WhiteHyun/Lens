import Testing
@testable import CodeEditorUI

struct JSONBodyTextTests {
  @Test
  func `format indents and keeps key order and number spelling`() {
    let formatted = JSONBodyText.formatted(#"{"z":1.0,"a":[1,{"b":"x, y: {}"}],"e":{},"f":[]}"#)
    #expect(formatted == """
      {
        "z": 1.0,
        "a": [
          1,
          {
            "b": "x, y: {}"
          }
        ],
        "e": {},
        "f": []
      }
      """)
  }

  @Test
  func `minify removes whitespace outside strings only`() {
    let minified = JSONBodyText.minified("""
      {
        "a b": "c  d",
        "e": [ 1, 2 ]
      }
      """)
    #expect(minified == #"{"a b":"c  d","e":[1,2]}"#)
  }

  @Test
  func `escaped quotes don't end a string`() {
    #expect(JSONBodyText.minified(#"{ "a": "x\" , y" }"#) == #"{"a":"x\" , y"}"#)
  }

  @Test
  func `invalid JSON says where and is left alone`() {
    let text = "{\n  \"a\": 1,\n  \"b\": }"
    let issue = JSONBodyText.issue(in: text)
    #expect(issue != nil)
    #expect(issue?.line == 3)
    #expect(JSONBodyText.formatted(text) == nil)
    #expect(JSONBodyText.minified(text) == nil)
  }

  @Test
  func `only one-line JSON pasted into an empty editor is formatted`() {
    #expect(JSONBodyText.pasteReplacement(existing: " \n", pasted: #"{"a":[1]}"#) == "{\n  \"a\": [\n    1\n  ]\n}")
    #expect(JSONBodyText.pasteReplacement(existing: "{}", pasted: #"{"a":1}"#) == nil)
    #expect(JSONBodyText.pasteReplacement(existing: "", pasted: "{\n\"a\": 1}") == nil)
    #expect(JSONBodyText.pasteReplacement(existing: "", pasted: "a=1&b=2") == nil)
    #expect(JSONBodyText.pasteReplacement(existing: "", pasted: "42") == nil)
  }

  @Test
  func `detection reads the content type, then the body`() {
    #expect(CodeEditorFormat.detect(body: "", contentType: "application/json; charset=utf-8") == .json)
    #expect(CodeEditorFormat.detect(body: #"[1, 2]"#, contentType: nil) == .json)
    #expect(CodeEditorFormat.detect(body: "a=1&b=2", contentType: "application/x-www-form-urlencoded") == .form)
    #expect(CodeEditorFormat.detect(body: "42", contentType: "text/plain") == .text)
  }
}
