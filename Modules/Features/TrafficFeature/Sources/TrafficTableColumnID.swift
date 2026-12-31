import Foundation

public enum TrafficTableColumnID: String, CaseIterable, Sendable {
  case sequenceNumber
  case method
  case status
  case origin
  case device
  case host
  case path
  case time
  case size
  case duration
  case requestSize
}
