import Foundation

@main
enum PeekTests {
  static func main() {
    let full = PeekMotion.frame(in: CGSize(width: 1000, height: 600))
    precondition(full == CGRect(x: 100, y: 6, width: 800, height: 588))
    precondition(PeekMotion.frame(in: .zero).size == CGSize(width: 1, height: 1))
    let start = PeekMotion.fallback(at: CGPoint(x: 400, y: 210))
    precondition(start == CGRect(x: 360, y: 190, width: 80, height: 40))

    var swipe = BackSwipe()
    precondition(!swipe.move(by: CGSize(width: 4, height: 0)))
    precondition(swipe.axis == .pending)
    precondition(!swipe.move(by: CGSize(width: 34, height: 2)))
    precondition(swipe.tug == 4.56)
    precondition(swipe.move(by: CGSize(width: 38, height: 0)))
    precondition(swipe.tug == 9.12 && abs(PeekMotion.scale(tug: swipe.tug) - 0.99088) < 1e-9)
    precondition(!swipe.move(by: CGSize(width: 10, height: 0)))
    precondition(!swipe.move(by: CGSize(width: -22, height: 0)))
    precondition(!swipe.finish(cancelled: false))
    precondition(swipe.axis == .pending && swipe.tug == 0)

    for delta in [CGSize(width: -10, height: 0), CGSize(width: 2, height: 20)] {
      precondition(!swipe.move(by: delta))
      precondition(!swipe.move(by: CGSize(width: 200, height: 0)))
      precondition(swipe.axis == .passthrough)
      precondition(!swipe.finish(cancelled: false))
    }
    for cancelled in [true, false] {
      precondition(swipe.move(by: CGSize(width: 200, height: 1)))
      precondition(swipe.tug <= 1.5 * PeekMotion.travel)
      precondition(swipe.finish(cancelled: cancelled) == !cancelled)
    }
  }
}
