import Foundation

/// What the helper can see of the AI apps: task names, status and token counts. Never chat text.
struct AISnapshot: Codable {
    struct Item: Codable {
        var id: String
        var app: String // "claude" or "chatgpt"
        var name: String
        var status: String
        /// The folder the session works in. Nil when it was started without one.
        var project: String?
        /// When the user last used it.
        var since: Date
        /// Opens this exact session, when the app supports that.
        var link: String?
    }

    var tasks: [Item]
    /// Tokens per local day ("2026-12-25"). Nil when this reading skipped usage.
    var claudeDays: [String: Int]?
    var chatGPTWeekTokens: Int
}
