import DesignTokens
import SwiftUI
import Testing
@testable import Lens

@MainActor
struct AppColorsTests {
  @Test
  func `GET method returns methodGet color`() {
    #expect(Color.forHTTPMethod("GET") == .methodGet)
  }

  @Test
  func `POST method returns methodPost color`() {
    #expect(Color.forHTTPMethod("POST") == .methodPost)
  }

  @Test
  func `PUT method returns methodPut color`() {
    #expect(Color.forHTTPMethod("PUT") == .methodPut)
  }

  @Test
  func `DELETE method returns methodDelete color`() {
    #expect(Color.forHTTPMethod("DELETE") == .methodDelete)
  }

  @Test
  func `PATCH method returns methodPatch color`() {
    #expect(Color.forHTTPMethod("PATCH") == .methodPatch)
  }

  @Test
  func `WS method returns methodWs color`() {
    #expect(Color.forHTTPMethod("WS") == .methodWs)
  }

  @Test
  func `unknown method returns secondary`() {
    #expect(Color.forHTTPMethod("OPTIONS") == .secondary)
    #expect(Color.forHTTPMethod("HEAD") == .secondary)
  }

  @Test
  func `method is case insensitive`() {
    #expect(Color.forHTTPMethod("get") == .methodGet)
    #expect(Color.forHTTPMethod("Post") == .methodPost)
  }

  @Test
  func `1xx status returns secondary`() {
    #expect(Color.forStatusCode(100) == .secondary)
    #expect(Color.forStatusCode(101) == .secondary)
    #expect(Color.forStatusCode(199) == .secondary)
  }

  @Test
  func `2xx status returns green`() {
    #expect(Color.forStatusCode(200) == .green)
    #expect(Color.forStatusCode(201) == .green)
    #expect(Color.forStatusCode(299) == .green)
  }

  @Test
  func `3xx status returns yellow`() {
    #expect(Color.forStatusCode(301) == .yellow)
    #expect(Color.forStatusCode(304) == .yellow)
  }

  @Test
  func `4xx status returns red`() {
    #expect(Color.forStatusCode(400) == .red)
    #expect(Color.forStatusCode(404) == .red)
    #expect(Color.forStatusCode(499) == .red)
  }

  @Test
  func `5xx status returns red`() {
    #expect(Color.forStatusCode(500) == .red)
    #expect(Color.forStatusCode(503) == .red)
  }

  @Test
  func `out of range status returns secondary`() {
    #expect(Color.forStatusCode(0) == .secondary)
    #expect(Color.forStatusCode(600) == .secondary)
    #expect(Color.forStatusCode(999) == .secondary)
  }
}
