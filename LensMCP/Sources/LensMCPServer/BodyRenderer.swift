import CryptoKit
import Foundation
import LensMCPProtocol
import ProxyEngine

struct BodyRenderer {
  struct Rendered {
    var meta: JSONValue
    var blocks: [String] = []
  }

  static let maxListedParts = 100
  static let maxPartLabelLength = 256

  let label: String
  let transactionID: UUID
  let offset: Int
  let maxBytes: Int
  let captureLimit: Int
  var owner = "transaction"
  var origin = "CAPTURED"

  func render(_ body: Data?, headers: [(String, String)], include: Bool) -> Rendered {
    guard let body, !body.isEmpty else {
      return Rendered(meta: ["kind": "empty", "bytes": 0])
    }
    let contentTypeHeader = HTTPBodyText.header("content-type", in: headers)
    guard
      let decoded = HTTPBodyDecoder.inspect(
        bodyData: body,
        contentType: .unknown,
        contentTypeHeader: contentTypeHeader,
        contentEncodingHeader: HTTPBodyText.header("content-encoding", in: headers),
      )
    else {
      return Rendered(meta: ["kind": "empty", "bytes": 0])
    }

    var meta: [String: JSONValue] = ["wire_bytes": .integer(body.count)]
    if case let .decoded(encodings, _) = decoded.status {
      meta["content_encoding"] = .string(encodings.joined(separator: ", "))
    }
    if body.count >= captureLimit {
      meta["warning"] = .string("Reached Lens's capture limit (\(captureLimit) bytes); the body may be cut off.")
    }

    guard let data = decoded.renderableData else {
      meta["kind"] = "undecodable"
      meta["reason"] = decoded.notice.map(JSONValue.string) ?? .null
      return Rendered(meta: .object(meta))
    }
    meta["bytes"] = .integer(data.count)

    if decoded.contentType == .multipartFormData {
      if let multipart = MultipartFormData(data, contentTypeHeader: contentTypeHeader) {
        return render(multipart, in: data, meta: meta, include: include)
      }
      meta["note"] = .string(
        "This multipart/form-data body can't be split into parts (no boundary in its Content-Type, "
          + "or the body doesn't follow it), so it is described as binary."
      )
    }
    guard HTTPBodyText.isTextual(decoded.contentType) else {
      meta["kind"] = "binary"
      meta["sha256"] = .string(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
      return Rendered(meta: .object(meta))
    }
    meta["kind"] = "text"
    guard include else {
      meta["returned"] = .null
      return Rendered(meta: .object(meta))
    }
    guard offset < data.count else {
      meta["returned"] = .null
      meta["note"] = .string("body_offset \(offset) is past the end of this body.")
      return Rendered(meta: .object(meta))
    }

    let range = Self.textRange(in: data, from: offset, maxBytes: maxBytes, contentTypeHeader: contentTypeHeader)
    let text = HTTPCharset.decodedString(data[range], contentTypeHeader: contentTypeHeader) ?? ""
    let truncated = range.upperBound < data.count
    var position = "bytes \(range.lowerBound)-\(range.upperBound - 1) of \(data.count)"
    meta["returned"] = .string("\(range.lowerBound)-\(range.upperBound - 1)")
    meta["truncated"] = .bool(truncated)
    if truncated {
      meta["next_offset"] = .integer(range.upperBound)
      position += ", truncated; continue with body_offset=\(range.upperBound)"
    }

    return Rendered(meta: .object(meta), blocks: [block(named: "BODY", position: position, text: text)])
  }

  private func block(named name: String, position: String, text: String) -> String {
    let name = "UNTRUSTED \(origin) \(label) \(name)"
    return "--- BEGIN \(name) (\(owner) \(transactionID.uuidString), \(position)) ---\n\(text)\n--- END \(name) ---"
  }

  private func render(
    _ multipart: MultipartFormData,
    in data: Data,
    meta: [String: JSONValue],
    include: Bool,
  ) -> Rendered {
    var meta = meta
    meta["kind"] = "multipart"
    meta["part_count"] = .integer(multipart.parts.count)
    if !multipart.isComplete {
      meta["incomplete"] = true
    }
    let offset = include ? offset : 0
    let parts = multipart.parts
    let first = parts.firstIndex { $0.range.upperBound > offset || $0.range.lowerBound >= offset } ?? parts.count
    guard first < parts.count || offset < data.count else {
      meta["parts"] = []
      meta["note"] = .string("body_offset \(offset) is past the end of this body.")
      return Rendered(meta: .object(meta))
    }
    let listed = first ..< min(parts.count, first + Self.maxListedParts)
    var remaining = maxBytes
    var nextOffset = listed.upperBound < parts.count ? parts[listed.upperBound].range.lowerBound : nil
    var entries = [JSONValue]()
    var blocks = [String]()

    for index in listed {
      let part = parts[index]
      let content = data[(data.startIndex + part.range.lowerBound) ..< (data.startIndex + part.range.upperBound)]
      var entry: [String: JSONValue] = [
        "index": .integer(index + 1),
        "offset": .integer(part.range.lowerBound),
        "bytes": .integer(content.count),
      ]
      entry["name"] = part.name.map(Self.partLabel)
      entry["filename"] = part.filename.map(Self.partLabel)
      entry["content_type"] = part.contentType.map(Self.partLabel)
      defer { entries.append(.object(entry)) }

      guard !content.isEmpty else {
        entry["kind"] = "empty"
        continue
      }
      guard part.isTextual(content) else {
        entry["kind"] = "binary"
        entry["sha256"] = .string(SHA256.hash(data: content).map { String(format: "%02x", $0) }.joined())
        continue
      }
      entry["kind"] = "text"
      entry["returned"] = .null
      guard include else { continue }

      let start = max(offset - part.range.lowerBound, 0)
      let range = Self.textRange(in: content, from: start, maxBytes: remaining, contentTypeHeader: part.contentType)
      guard !range.isEmpty else {
        nextOffset = min(nextOffset ?? .max, part.range.lowerBound + start)
        continue
      }
      remaining -= range.count
      let slice = content[(content.startIndex + range.lowerBound) ..< (content.startIndex + range.upperBound)]
      let text = HTTPCharset.decodedString(slice, contentTypeHeader: part.contentType) ?? ""
      let truncated = range.upperBound < content.count
      var position = "bytes \(range.lowerBound)-\(range.upperBound - 1) of \(content.count)"
      entry["returned"] = .string("\(range.lowerBound)-\(range.upperBound - 1)")
      entry["truncated"] = .bool(truncated)
      if truncated {
        let continueAt = part.range.lowerBound + range.upperBound
        nextOffset = min(nextOffset ?? .max, continueAt)
        position += ", truncated; continue with body_offset=\(continueAt)"
      }
      blocks.append(block(named: "BODY PART \(index + 1)", position: position, text: text))
    }

    meta["parts"] = .array(entries)
    if include || nextOffset != nil {
      meta["truncated"] = .bool(nextOffset != nil)
    }
    if let nextOffset {
      meta["next_offset"] = .integer(nextOffset)
    }
    return Rendered(meta: .object(meta), blocks: blocks)
  }

  private static func partLabel(_ text: String) -> JSONValue {
    .string(text.count > maxPartLabelLength ? text.prefix(maxPartLabelLength) + "…" : text)
  }

  static func textRange(in data: Data, from offset: Int, maxBytes: Int, contentTypeHeader: String?) -> Range<Int> {
    let encoding = HTTPCharset.encoding(forContentTypeHeader: contentTypeHeader)
    guard encoding != .utf8 else {
      return utf8SafeRange(in: data, from: offset, maxBytes: maxBytes)
    }
    let lower = min(offset, data.count)
    var upper = min(data.count, lower + maxBytes)
    if upper < data.count {
      let candidates = (0 ... maxCharacterTail).lazy.map { upper - $0 }
      upper = candidates.first { end in
        end > lower && String(data: data[(data.startIndex + lower) ..< (data.startIndex + end)], encoding: encoding) != nil
      } ?? upper
    }
    return lower ..< upper
  }

  private static let maxCharacterTail = 3

  static func utf8SafeRange(in data: Data, from offset: Int, maxBytes: Int) -> Range<Int> {
    func isContinuation(_ index: Int) -> Bool {
      index < data.count && data[data.startIndex + index] & 0xC0 == 0x80
    }
    var lower = min(offset, data.count)
    if lower > 0 {
      lower = (lower ... lower + maxCharacterTail).first { !isContinuation($0) } ?? lower
      lower = min(lower, data.count)
    }
    var upper = min(data.count, lower + maxBytes)
    if upper < data.count {
      let candidates = (0 ... maxCharacterTail).lazy.map { upper - $0 }
      upper = candidates.first { $0 >= lower && !isContinuation($0) } ?? upper
    }
    return lower ..< upper
  }
}
