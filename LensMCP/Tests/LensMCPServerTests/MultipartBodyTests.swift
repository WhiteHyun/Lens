import CryptoKit
import Foundation
import LensMCPProtocol
import LensMCPServer
import Testing

struct MultipartBodyTests {
  private let id: UUID = .init()
  private let contentType = ("Content-Type", "multipart/form-data; boundary=----LensBoundary7MA4")

  private struct Part {
    var headers: [String]
    var content: Data

    init(_ disposition: String, type: String? = nil, _ content: Data) {
      headers = ["Content-Disposition: form-data; \(disposition)"] + (type.map { ["Content-Type: \($0)"] } ?? [])
      self.content = content
    }

    init(_ disposition: String, type: String? = nil, _ text: String) {
      self.init(disposition, type: type, Data(text.utf8))
    }
  }

  private func multipart(_ parts: [Part], boundary: String = "----LensBoundary7MA4") -> Data {
    var body = Data()
    for part in parts {
      body += Data("--\(boundary)\r\n\(part.headers.joined(separator: "\r\n"))\r\n\r\n".utf8) + part.content + Data("\r\n".utf8)
    }
    return body + Data("--\(boundary)--\r\n".utf8)
  }

  private func call(
    _ body: Data,
    headers: [(String, String)]? = nil,
    captureLimit: Int? = nil,
    _ arguments: [String: JSONValue] = [:],
  ) async -> ToolResult {
    var status = LensStatus.fixture
    status.captureLimitBytes = captureLimit ?? status.captureLimitBytes
    let toolbox = MCPToolbox(snapshots: FixedSnapshots(
      status: status,
      transactions: [
        .fixture(id: id, seq: 1, method: "POST", requestHeaders: headers ?? [contentType], requestBody: body)
      ],
    ))
    var arguments = arguments
    arguments["id"] = .string(id.uuidString)
    return await toolbox.call("get_transaction", arguments: .object(arguments))
  }

  private func blocks(_ result: ToolResult) -> [String] {
    result.texts.filter { $0.contains("REQUEST BODY") }
  }

  private let signUp: [Part] = [
    Part(#"name="email""#, "user@example.com"),
    Part(#"name="profile""#, type: "application/json", #"{"nickname":"lens","age":"30"}"#),
    Part(#"name="avatar"; filename="me.png""#, type: "image/png", Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])),
  ]

  @Test
  func `text fields come back in their own blocks, by part number`() async throws {
    let body = multipart(signUp)

    let result = await call(body)

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["kind"] == "multipart")
    #expect(meta["bytes"] == .integer(body.count))
    #expect(meta["part_count"] == 3)
    #expect(meta["truncated"] == false)
    #expect(meta["next_offset"] == nil)
    #expect(meta["incomplete"] == nil)
    #expect(meta["parts"]?[0] == [
      "index": 1,
      "name": "email",
      "kind": "text",
      "offset": 72,
      "bytes": 16,
      "returned": "0-15",
      "truncated": false,
    ])
    #expect(meta["parts"]?[1]?["name"] == "profile")
    #expect(meta["parts"]?[1]?["content_type"] == "application/json")
    #expect(blocks(result) == [
      """
      --- BEGIN UNTRUSTED CAPTURED REQUEST BODY PART 1 (transaction \(id.uuidString), bytes 0-15 of 16) ---
      user@example.com
      --- END UNTRUSTED CAPTURED REQUEST BODY PART 1 ---
      """,
      """
      --- BEGIN UNTRUSTED CAPTURED REQUEST BODY PART 2 (transaction \(id.uuidString), bytes 0-29 of 30) ---
      {"nickname":"lens","age":"30"}
      --- END UNTRUSTED CAPTURED REQUEST BODY PART 2 ---
      """,
    ])
  }

  @Test
  func `a file part is described by name, type, size and hash, never sent`() async throws {
    let result = await call(multipart(signUp))

    let file = try #require(try result.json()["request"]?["body"]?["parts"]?[2])
    #expect(file["index"] == 3)
    #expect(file["name"] == "avatar")
    #expect(file["filename"] == "me.png")
    #expect(file["content_type"] == "image/png")
    #expect(file["kind"] == "binary")
    #expect(file["bytes"] == 6)
    #expect(file["sha256"]?.stringValue
      == SHA256.hash(data: Data([0x89, 0x50, 0x4E, 0x47, 0x00, 0xFF])).map { String(format: "%02x", $0) }.joined())
    #expect(file["returned"] == nil)
    #expect(!result.texts.contains { $0.contains("PART 3") })
  }

  @Test
  func `a part over the byte limit is cut, and next_offset continues it`() async throws {
    let body = multipart([
      Part(#"name="a""#, "가나다라마"),
      Part(#"name="b""#, "tail"),
    ])

    let first = await call(body, ["max_body_bytes": 6])

    let meta = try #require(try first.json()["request"]?["body"])
    let partOffset = try #require(meta["parts"]?[0]?["offset"]?.intValue)
    #expect(meta["truncated"] == true)
    #expect(meta["next_offset"] == .integer(partOffset + 6))
    #expect(meta["parts"]?[0]?["returned"] == "0-5")
    #expect(meta["parts"]?[0]?["truncated"] == true)
    #expect(meta["parts"]?[1]?["kind"] == "text")
    #expect(meta["parts"]?[1]?["returned"] == .null)
    #expect(blocks(first).count == 1)
    #expect(blocks(first)[0].contains("bytes 0-5 of 15, truncated; continue with body_offset=\(partOffset + 6)) ---\n가나\n"))

    let second = await call(body, ["body_offset": .integer(partOffset + 6), "max_body_bytes": 64])

    let rest = try #require(try second.json()["request"]?["body"])
    #expect(rest["truncated"] == false)
    #expect(rest["parts"]?[0]?["returned"] == "6-14")
    #expect(blocks(second).count == 2)
    #expect(blocks(second)[0].contains("BODY PART 1 (transaction \(id.uuidString), bytes 6-14 of 15) ---\n다라마\n"))
    #expect(blocks(second)[1].contains("BODY PART 2 (transaction \(id.uuidString), bytes 0-3 of 4) ---\ntail\n"))
  }

  @Test
  func `a part's offset as body_offset starts the answer at that part`() async throws {
    let body = multipart(signUp)
    let whole = try #require(try await call(body).json()["request"]?["body"]?["parts"])
    let profileOffset = try #require(whole[1]?["offset"]?.intValue)

    let result = await call(body, ["body_offset": .integer(profileOffset)])

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["part_count"] == 3)
    #expect(meta["parts"]?[0]?["index"] == 2)
    #expect(meta["parts"]?[1]?["index"] == 3)
    #expect(meta["parts"]?[2] == nil)
    #expect(blocks(result).count == 1)
    #expect(blocks(result)[0].contains("BODY PART 2"))

    let past = try await call(body, ["body_offset": .integer(body.count)]).json()["request"]?["body"]
    #expect(past?["parts"] == [])
    #expect(past?["note"]?.stringValue?.contains("past the end") == true)
  }

  @Test
  func `binary parts and part headers don't count against the byte limit`() async throws {
    let body = multipart([
      Part(#"name="file"; filename="a.bin""#, type: "application/octet-stream", Data(repeating: 0, count: 4096)),
      Part(#"name="after""#, "still here"),
    ])

    let result = await call(body, ["max_body_bytes": 10])

    #expect(try result.json()["request"]?["body"]?["truncated"] == false)
    #expect(blocks(result).count == 1)
    #expect(blocks(result)[0].contains("\nstill here\n"))
  }

  @Test
  func `without a boundary the body is described as binary, with the reason`() async throws {
    let body = multipart(signUp)

    for headers in [[("Content-Type", "multipart/form-data")], [("Content-Type", "multipart/form-data; boundary=other")]] {
      let result = await call(body, headers: headers)

      let meta = try #require(try result.json()["request"]?["body"])
      #expect(meta["kind"] == "binary")
      #expect(meta["bytes"] == .integer(body.count))
      #expect(meta["sha256"]?.stringValue?.count == 64)
      #expect(meta["note"]?.stringValue?.contains("can't be split into parts") == true)
      #expect(meta["parts"] == nil)
      #expect(blocks(result).isEmpty)
    }
  }

  @Test
  func `a body cut at the capture limit gives the parts it has and says it is incomplete`() async throws {
    let whole = multipart([
      Part(#"name="email""#, "user@example.com"),
      Part(#"name="notes"; filename="notes.txt""#, type: "text/plain", String(repeating: "line\n", count: 40)),
    ])
    let cut = Data(whole.prefix(whole.count - 120))

    let result = await call(cut, captureLimit: cut.count)

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["kind"] == "multipart")
    #expect(meta["incomplete"] == true)
    #expect(meta["warning"]?.stringValue?.contains("capture limit") == true)
    #expect(meta["part_count"] == 2)
    let lastOffset = try #require(meta["parts"]?[1]?["offset"]?.intValue)
    #expect(meta["parts"]?[1]?["bytes"] == .integer(cut.count - lastOffset))
    #expect(blocks(result).count == 2)
    #expect(blocks(result)[0].contains("\nuser@example.com\n"))
  }

  @Test
  func `a part in another charset is decoded with it, from its first byte`() async throws {
    let eucKR = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
    ))
    let korean = try #require("가나다".data(using: eucKR))
    let body = multipart([
      Part(#"name="name""#, type: "text/plain; charset=euc-kr", korean),
      Part(#"name="city""#, Data([0x4D, 0xE1, 0x6C, 0x61, 0x67, 0x61])),
    ])

    let result = await call(body)

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["parts"]?[0]?["kind"] == "text")
    #expect(meta["parts"]?[0]?["returned"] == "0-5")
    #expect(meta["parts"]?[1]?["kind"] == "text")
    #expect(blocks(result)[0].contains("bytes 0-5 of 6) ---\n가나다\n"))
    #expect(blocks(result)[1].contains("\nMálaga\n"))
  }

  @Test
  func `a text body in another charset keeps its first characters`() async throws {
    let eucKR = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
    ))
    let korean = try #require("가나다".data(using: eucKR))

    let result = await call(korean, headers: [("Content-Type", "text/plain; charset=euc-kr")])

    #expect(blocks(result) == [
      """
      --- BEGIN UNTRUSTED CAPTURED REQUEST BODY (transaction \(id.uuidString), bytes 0-5 of 6) ---
      가나다
      --- END UNTRUSTED CAPTURED REQUEST BODY ---
      """
    ])
  }

  @Test
  func `leaving the body out still lists its parts`() async throws {
    let result = await call(multipart(signUp), ["body": "response"])

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["kind"] == "multipart")
    #expect(meta["parts"]?[0]?["name"] == "email")
    #expect(meta["parts"]?[0]?["returned"] == .null)
    #expect(meta["parts"]?[2]?["sha256"]?.stringValue?.count == 64)
    #expect(meta["truncated"] == nil)
    #expect(blocks(result).isEmpty)
  }

  @Test
  func `an empty field, a nested multipart and a long name`() async throws {
    let body = multipart([
      Part(#"name="nickname""#, ""),
      Part(#"name="files""#, type: "multipart/mixed; boundary=inner", "--inner\r\n\r\nx\r\n--inner--"),
      Part("name=\"\(String(repeating: "n", count: 300))\"", "v"),
    ])

    let parts = try #require(try await call(body).json()["request"]?["body"]?["parts"])

    #expect(parts[0]?["kind"] == "empty")
    #expect(parts[0]?["bytes"] == 0)
    #expect(parts[1]?["kind"] == "binary")
    #expect(parts[2]?["name"]?.stringValue == String(repeating: "n", count: 256) + "…")
  }

  @Test
  func `more parts than one answer lists are reached with next_offset`() async throws {
    let body = multipart((1 ... 130).map { Part("name=\"f\($0)\"", "v\($0)") })

    let first = try #require(try await call(body).json()["request"]?["body"])

    #expect(first["part_count"] == 130)
    #expect(first["parts"]?[99]?["index"] == 100)
    #expect(first["parts"]?[100] == nil)
    #expect(first["truncated"] == true)
    let next = try #require(first["next_offset"]?.intValue)

    let second = await call(body, ["body_offset": .integer(next)])

    let rest = try #require(try second.json()["request"]?["body"])
    #expect(rest["parts"]?[0]?["index"] == 101)
    #expect(rest["parts"]?[29]?["index"] == 130)
    #expect(rest["parts"]?[30] == nil)
    #expect(rest["truncated"] == false)
    #expect(blocks(second).first?.contains("BODY PART 101 (") == true)
    #expect(blocks(second).first?.contains("\nv101\n") == true)
  }

  @Test
  func `a field in an undeclared charset is returned from its first byte`() async throws {
    let bytes = Data([0xB0, 0xA1, 0xB3, 0xAA, 0xB4, 0xD9])

    let result = await call(multipart([Part(#"name="name""#, bytes)]))

    #expect(try result.json()["request"]?["body"]?["parts"]?[0]?["returned"] == "0-5")
    let latin1 = try #require(String(data: bytes, encoding: .isoLatin1))
    #expect(blocks(result)[0].contains("bytes 0-5 of 6) ---\n\(latin1)\n"))
  }

  @Test
  func `a page in a multi-byte charset ends on a character, not inside one`() async throws {
    let eucKR = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
      CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)
    ))
    let body = try multipart([Part(#"name="name""#, type: "text/plain; charset=euc-kr", #require("가나다".data(using: eucKR)))])

    let first = await call(body, ["max_body_bytes": 3])

    let meta = try #require(try first.json()["request"]?["body"])
    #expect(meta["parts"]?[0]?["returned"] == "0-1")
    #expect(blocks(first)[0].contains("\n가\n"))
    let next = try #require(meta["next_offset"]?.intValue)

    let second = await call(body, ["body_offset": .integer(next)])

    #expect(blocks(second)[0].contains("bytes 2-5 of 6) ---\n나다\n"))
  }

  @Test
  func `body_offset for the other body doesn't hide the parts of one left out`() async throws {
    let result = await call(multipart(signUp), ["body": "response", "body_offset": 40000])

    let meta = try #require(try result.json()["request"]?["body"])
    #expect(meta["parts"]?[0]?["name"] == "email")
    #expect(meta["note"] == nil)
  }

  @Test
  func `a last part that starts where a cut body ends is still reached`() async throws {
    let whole = multipart((1 ... 101).map { Part("name=\"f\($0)\"", "v") })
    let cut = Data(whole.prefix(whole.count - 3 - "------LensBoundary7MA4--\r\n".utf8.count))

    let first = try #require(try await call(cut).json()["request"]?["body"])

    #expect(first["incomplete"] == true)
    #expect(first["part_count"] == 101)
    #expect(first["next_offset"] == .integer(cut.count))

    let rest = try #require(try await call(cut, ["body_offset": .integer(cut.count)]).json()["request"]?["body"])
    #expect(rest["parts"]?[0]?["index"] == 101)
    #expect(rest["parts"]?[0]?["kind"] == "empty")
    #expect(rest["note"] == nil)

    let past = try await call(cut, ["body_offset": .integer(cut.count + 1)]).json()["request"]?["body"]
    #expect(past?["note"]?.stringValue?.contains("past the end") == true)
  }
}
