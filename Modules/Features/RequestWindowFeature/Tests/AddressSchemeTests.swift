import ComposableArchitecture
import Testing
@testable import RequestWindowFeature

struct AddressSchemeTests {
  @Test(arguments: [
    ("api.example.com/users?page=2", "https://api.example.com/users?page=2"),
    ("  api.example.com ", "https://api.example.com"),
    ("API.Example.com:8443", "https://API.Example.com:8443"),
    ("한글.example.com", "https://한글.example.com"),
    ("backend:8080/health", "https://backend:8080/health"),
    ("api.{{domain}}/me", "https://api.{{domain}}/me"),
    ("api.example.com:{{port}}", "https://api.example.com:{{port}}"),
    ("api.example.com?next=http://a.test", "https://api.example.com?next=http://a.test"),
  ])
  func `a host goes out over https`(typed: String, completed: String) {
    expectNoDifference(AddressScheme.completed(typed), completed)
  }

  @Test(arguments: [
    ("localhost:3000/users", "http://localhost:3000/users"),
    ("LOCALHOST", "http://LOCALHOST"),
    ("app.localhost", "http://app.localhost"),
    ("my-mac.local:8080", "http://my-mac.local:8080"),
    ("192.168.0.10:3000", "http://192.168.0.10:3000"),
    ("127.0.0.1", "http://127.0.0.1"),
    ("[::1]:3000/users", "http://[::1]:3000/users"),
    ("localhost:{{port}}", "http://localhost:{{port}}"),
  ])
  func `this Mac, its network and an IP address are asked over http`(typed: String, completed: String) {
    expectNoDifference(AddressScheme.completed(typed), completed)
  }

  @Test(arguments: [
    "",
    "https://",
    "https://api.example.com",
    "HTTP://api.example.com",
    "ftp://files.example.com",
    "{{baseUrl}}/me",
    "{{baseUrl}}",
    "/users/1",
    "users",
    "users/1",
    "v1.2/users",
    "300.1.1.1",
    "api.example.com:",
    "api example.com",
    "curl https://api.example.com",
  ])
  func `what has a scheme, or doesn't read as a host, is left as it is`(typed: String) {
    expectNoDifference(AddressScheme.completed(typed), nil)
  }
}
