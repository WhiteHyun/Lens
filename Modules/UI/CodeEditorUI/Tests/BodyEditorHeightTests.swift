import CoreGraphics
import Testing
@testable import CodeEditorUI

struct BodyEditorHeightTests {
  private let mapLocal: BodyEditorHeight = .init(defaultHeight: 240)

  @Test
  func `nothing saved is the default height, and a dragged height is kept within the range`() {
    #expect(mapLocal.height(saved: 0, contentHeight: 500) == 240)
    #expect(mapLocal.height(saved: 400, contentHeight: 500) == 400)
    #expect(mapLocal.height(saved: 40, contentHeight: 500) == BodyEditorHeight.minimum)
    #expect(mapLocal.height(saved: 5000, contentHeight: 500) == BodyEditorHeight.maximum)
  }

  @Test
  func `a place that fits gives every body its own height`() {
    let fit = BodyEditorHeight.savedFit
    #expect(mapLocal.height(saved: fit, contentHeight: 470) == 470)
    #expect(mapLocal.height(saved: fit, contentHeight: 610.2) == 611)
    #expect(mapLocal.height(saved: fit, contentHeight: 9000) == BodyEditorHeight.maximum)
    #expect(mapLocal.height(saved: fit, contentHeight: 80) == 240)
  }

  @Test
  func `the default height is saved as nothing, so a new default reaches it`() {
    #expect(mapLocal.saved(for: 240) == 0)
    #expect(mapLocal.saved(for: 400) == 400)
    #expect(BodyEditorHeight(defaultHeight: 300).height(saved: mapLocal.saved(for: 240), contentHeight: 0) == 300)
  }

  @Test
  func `dragging the edge follows the pointer between the minimum and the maximum`() {
    #expect(mapLocal.dragged(from: 240, by: 100.4) == 340)
    #expect(mapLocal.dragged(from: 240, by: -60) == 180)
    #expect(mapLocal.dragged(from: 240, by: -500) == BodyEditorHeight.minimum)
    #expect(mapLocal.dragged(from: 240, by: 5000) == BodyEditorHeight.maximum)
  }

  @Test
  func `there is something to fit only when the body is taller than the default`() {
    #expect(mapLocal.canFit(502))
    #expect(mapLocal.canFit(80) == false)
    #expect(mapLocal.canFit(240) == false)
  }

  @Test
  func `the size button fits from the default and returns to it from anywhere else`() {
    let fit = BodyEditorHeight.savedFit
    #expect(mapLocal.toggled(saved: 0, contentHeight: 502) == fit)
    #expect(mapLocal.toggled(saved: fit, contentHeight: 502) == 0)
    #expect(mapLocal.toggled(saved: 180, contentHeight: 502) == 0)
    #expect(mapLocal.toggled(saved: 0, contentHeight: 80) == 0)
  }

  @Test
  func `each place keeps its height under its own key`() {
    #expect(BodyEditorPlace.allCases.map(\.storageKey) == ["bodyEditorHeight.mapLocal", "bodyEditorHeight.rewrite"])
  }
}
