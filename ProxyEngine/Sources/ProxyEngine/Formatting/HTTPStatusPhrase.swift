import NIOHTTP1

public enum HTTPStatusPhrase {
  public static func standard(for code: Int) -> String {
    HTTPResponseStatus(statusCode: code).reasonPhrase
  }
}
