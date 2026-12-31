import Foundation
import Testing
@testable import Lens

struct TeamTextSequenceTests {
  @Test
  func `concurrent inserts preserve their runs and converge in any delivery order`() throws {
    let original = try #require(TeamTextSequence(text: "A🚀Z", rule: UUID(), revision: 1))
    let a = try #require(original.editing("A왼쪽🚀Z"))
    let b = try #require(original.editing("A오른쪽🚀Z"))
    let c = try #require(original.editing("A🚀!Z"))
    let ab = try #require(a.joined(with: b))
    #expect(["A왼쪽오른쪽🚀Z", "A오른쪽왼쪽🚀Z"].contains(ab.text))
    let result = try #require(ab.joined(with: c))
    let bc = try #require(c.joined(with: b))
    #expect(bc.joined(with: a)?.text == result.text)
    #expect(result.joined(with: ab)?.layout == result.layout)
    #expect(result.joined(with: a)?.text == result.text)
    #expect(result.text.hasSuffix("🚀!Z"))
    let next = try #require(result.editing(result.text + "✅"))
    #expect(original.joined(with: next)?.text == next.text)
  }

  @Test
  func `a deleted anchor keeps concurrent insertions and never restores the deleted text`() throws {
    let seed = try #require(TeamTextSequence(text: "가나다", rule: UUID(), revision: 1))
    let deletion = try #require(seed.editing("가다"))
    let insertion = try #require(seed.editing("가나ⓐ다"))
    let both = try #require(deletion.joined(with: insertion))
    #expect(both.text == "가ⓐ다")
    let wire = try JSONEncoder().encode(both.layout)
    #expect(!String(decoding: wire, as: UTF8.self).contains("나"))
    let layout = try JSONDecoder().decode(TeamTextSequence.Layout.self, from: wire)
    let restored = try #require(TeamTextSequence(text: both.text, layout: layout))
    #expect(restored.joined(with: seed)?.text == both.text)
    #expect(TeamTextSequence(text: "other", layout: layout) == nil)
    let cleared = try #require(restored.editing(""))
    #expect(cleared.joined(with: insertion)?.text == "")
    #expect(cleared.editing("새 글")?.text == "새 글")
  }

  @Test
  func `cyclic or oversized remote runs cannot be traversed`() {
    let id = UUID()
    let cycle = TeamTextSequence.Run(id: id, after: .init(run: id, offset: 0), clock: 1, length: 1)
    #expect(TeamTextSequence.Layout(epoch: 1, runs: [cycle], cuts: []).order() == nil)
    let large = TeamTextSequence.Run(id: id, after: nil, clock: 0, length: Int.max)
    #expect(TeamTextSequence.Layout(epoch: 1, runs: [large], cuts: []).order() == nil)
    let first = TeamTextSequence.Run(id: id, after: nil, clock: 0, length: 1)
    let second = TeamTextSequence.Run(id: id, after: nil, clock: 1, length: 1)
    #expect(TeamTextSequence.Layout(epoch: 1, runs: [first, second], cuts: []).order() == nil)
  }
}
