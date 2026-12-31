import Foundation

public enum WhatsNewReleases {
  public static let all: [WhatsNewRelease] = [
    WhatsNewRelease(version: AppVersion(1, 15), items: [
      WhatsNewRelease.Item(
        id: "rules-per-simulator",
        symbol: "iphone",
        title: "Different Rules for Each Simulator",
        message: """
          In a rule or folder, use Sent From to choose the simulators and devices it applies to. \
          You can test one app in several simulators at once, each with its own responses.
          """,
        destination: .rules,
      ),
      WhatsNewRelease.Item(
        id: "traffic-per-simulator",
        symbol: "list.bullet.indent",
        title: "See Traffic by Simulator",
        message: """
          Each simulator that sends requests has a row under This Mac in the sidebar, with its apps inside. \
          Click a simulator to see only its requests.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "chat-motion",
        symbol: "hand.draw",
        title: "Drag the Chat Pane into Place",
        message: """
          Open Lens Chat with ⌘J and drag the grip at the start of either pane's bar. \
          The pane follows the pointer and the other one makes room. Chat also shows each step while it works.
          """,
        destination: .traffic,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 14), items: [
      WhatsNewRelease.Item(
        id: "oauth-tokens",
        symbol: "key.fill",
        title: "Get OAuth 2.0 Tokens",
        message: """
          Choose OAuth 2.0 in a request's Auth tab, then log in with your browser or a client secret. \
          Lens adds the token to your requests and gets a new one when the server answers 401.
          """,
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "undo-deletes",
        symbol: "arrow.uturn.backward",
        title: "Undo a Delete",
        message: """
          Rules, saved requests, collections and sessions are deleted right away. \
          Press ⌘Z or click Undo to bring them back while Lens is open.
          """,
        destination: .rules,
      ),
      WhatsNewRelease.Item(
        id: "failure-reasons",
        symbol: "exclamationmark.triangle",
        title: "See Why a Request Failed",
        message: """
          A failed request now says what went wrong, such as a server name that was not found or an untrusted certificate. \
          Binary bodies open as hex, and WebSocket messages can be searched.
          """,
        destination: .traffic,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 13), items: [
      WhatsNewRelease.Item(
        id: "sidebar-tiles",
        symbol: "sidebar.left",
        title: "New Sidebar",
        message: """
          All Traffic, Rules and Sessions are now tiles at the top. Press ⌘1 to ⌘4 to switch pages. \
          If you hide the sidebar, move the pointer to the left edge of the window to show it.
          """,
      ),
      WhatsNewRelease.Item(
        id: "keep-your-place",
        symbol: "arrow.left.arrow.right",
        title: "Keep Your Place in Traffic",
        message: """
          The list stays still while you read a request, even as new ones arrive. \
          Press ⌘[ to return to the page and request you were on.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "edit-compressed-bodies",
        symbol: "doc.zipper",
        title: "Edit Compressed Bodies",
        message: """
          Breakpoints and Rewrite rules can edit bodies compressed with gzip, Brotli, deflate or Zstandard. \
          Lens sends an edited body uncompressed and updates its headers.
          """,
        destination: .rules,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 12), items: [
      WhatsNewRelease.Item(
        id: "drag-traffic-to-collections",
        symbol: "folder.badge.plus",
        title: "Save Multiple Requests",
        message: """
          Drag selected requests from Traffic over Collections. \
          When it opens, drop them into a folder to save copies.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "compare-in-peek",
        symbol: "rectangle.split.2x1",
        title: "Compare Requests in Traffic",
        message: """
          Select a completed request, then Shift-click another. \
          Click Compare in the preview to see only the differences.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "rename-request-tab",
        symbol: "square.and.pencil",
        title: "Rename a Request in Its Tab",
        message: """
          Double-click a request tab in Collections to edit its name. \
          Press Return to save the name or Esc to cancel.
          """,
        destination: .collections,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 11), items: [
      WhatsNewRelease.Item(
        id: "traffic-chat",
        symbol: "bubble.left.and.bubble.right",
        title: "Ask About Captured Traffic",
        message: """
          Press ⌘J to open Lens Chat. \
          Drag a request into the chat and ask about its status or timing with Apple Intelligence.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "chat-mock-once",
        symbol: "square.3.layers.3d",
        title: "Mock a Response Once",
        message: """
          With MCP control enabled, preview the response in chat. \
          Approve once or allow more one-time mocks for the same method and URL in this chat.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "move-traffic-markers",
        symbol: "flag",
        title: "Mark a Test Between Requests",
        message: """
          Insert a marker between rows in Traffic. \
          Drag its flag to move the boundary or click the count to see just those requests.
          """,
        destination: .traffic,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 10), items: [
      WhatsNewRelease.Item(
        id: "save-to-team",
        symbol: "person.2",
        title: "Save to Your Team Space",
        message: """
          Select a Team Space in the sidebar. Changes you save in Rules and Collections sync automatically with your team.
          """,
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "local-rule-switches",
        symbol: "switch.2",
        title: "Choose Which Rules Run on This Mac",
        message: """
          New rules from teammates start off. Even with view-only access, you can turn them on or off on this Mac.
          """,
        destination: .rules,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 9), items: [
      WhatsNewRelease.Item(
        id: "peek-traffic",
        symbol: "eye",
        title: "Preview a Request",
        message: "Shift-click a row in Traffic to see its request and response. Press Esc to return to your selection.",
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "watch-json",
        symbol: "tablecells",
        title: "Watch a JSON Value",
        message: "Right-click a line in a JSON response to watch the last two values or add a column to Traffic.",
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "mark-traffic",
        symbol: "flag",
        title: "Mark a Test Run",
        message: "Press ⌃⌥M before a test. Open Traffic Tools to see the group in the waterfall or save it to Sessions.",
        destination: .traffic,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 8), items: [
      WhatsNewRelease.Item(
        id: "team-spaces",
        symbol: "person.2",
        title: "Share a Team Space",
        message: """
          Right-click an empty area of the sidebar to share a copy of your rules and collections. \
          Edit together and choose which version runs on each Mac.
          """,
      ),
      WhatsNewRelease.Item(
        id: "compare-responses",
        symbol: "rectangle.split.2x1",
        title: "Compare Responses",
        message: "Keep requests open in tabs. In History, pick an earlier response to compare with the latest one.",
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "preview-imports",
        symbol: "square.and.arrow.down",
        title: "Choose Requests to Import",
        message: "Preview a Postman or OpenAPI file and skip requests you’ve already saved.",
        destination: .collections,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 7), items: [
      WhatsNewRelease.Item(
        id: "edit-requests-in-collections",
        symbol: "square.and.pencil",
        title: "Edit Requests in Collections",
        message: """
          Click a saved request to edit and send it beside the list. \
          The response opens under the request.
          """,
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "environments",
        symbol: "square.stack.3d.up",
        title: "Environments",
        message: """
          Keep a set of variable values for each server, such as Dev and Prod, \
          and pick which one a request is sent with.
          """,
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "collection-auth-and-headers",
        symbol: "key",
        title: "Collection Auth and Headers",
        message: """
          Set auth and headers on a collection, and every request in it is sent with them. \
          On a 401, Lens can refresh the token and send again.
          """,
        destination: .collections,
      ),
    ]),
    WhatsNewRelease(version: AppVersion(1, 6), items: [
      WhatsNewRelease.Item(
        id: "search-headers-and-bodies",
        symbol: "text.magnifyingglass",
        title: "Search Headers and Bodies",
        message: """
          Choose where the search field looks: URL and host, headers, or bodies. \
          Matches are marked in the body so you can step through them.
          """,
        destination: .traffic,
      ),
      WhatsNewRelease.Item(
        id: "request-variables",
        symbol: "curlybraces",
        title: "Request Variables",
        message: "Save a value from a response, like a login token, and reuse it in later requests as {{name}}.",
        destination: .collections,
      ),
      WhatsNewRelease.Item(
        id: "map-local-match-limits",
        symbol: "number",
        title: "Map Local Match Limits",
        message: """
          Set a rule to answer a fixed number of times, then pass requests to the next rule or the server. \
          Useful for testing retries.
          """,
        destination: .rules,
      ),
    ]),
  ]

  public static let releaseNotesURL: URL? = URL(string: "https://lens.whitehyun.com/releases/")
}
