import Foundation

enum BotSetup {
    static let slackManifest = """
    {
      "display_information": { "name": "Heka" },
      "features": {
        "bot_user": { "display_name": "Heka", "always_online": false },
        "app_home": { "messages_tab_enabled": true, "messages_tab_read_only_enabled": false }
      },
      "oauth_config": { "scopes": { "bot": ["app_mentions:read", "chat:write", "im:history", "im:read"] } },
      "settings": {
        "event_subscriptions": { "bot_events": ["app_mention", "message.im"] },
        "interactivity": { "is_enabled": false },
        "org_deploy_enabled": false,
        "socket_mode_enabled": true,
        "token_rotation_enabled": false
      }
    }
    """

    static func steps(_ kind: BotConnectorKind) -> [String] {
        switch kind {
        case .telegram:
            [String(localized: "In Telegram, open @BotFather and send /newbot. Choose a name and a username."),
             String(localized: "Copy the token BotFather gives you and paste it below."),
             String(localized: "Send any message to your new bot: it answers with your Telegram user id."),
             String(localized: "Add that id to the allowed users below, then save. Nobody else can command the bot.")]
        case .slack:
            [String(localized: "Open api.slack.com/apps, choose Create New App, then From a manifest, and paste the manifest below."),
             String(localized: "Install the app to your workspace and copy the Bot User OAuth Token (xoxb-…) from OAuth & Permissions."),
             String(localized: "In Basic Information, create an App-Level Token with the connections:write scope and copy it (xapp-…)."),
             String(localized: "Paste both tokens below. Send the bot a direct message: it answers with your Slack user id, to add to the allowed users. A mention in a channel by someone not allowed gets no reply.")]
        case .github:
            [String(localized: "Heka reads the comments of the project’s repository with the gh tool, so run “gh auth login” once in a terminal."),
             String(localized: "Someone allowed writes a comment containing the trigger on an issue or pull request, for example “@heka fix this”."),
             String(localized: "Heka answers on the same issue or pull request, as the account signed in to gh. Add the GitHub logins that may command the bot to the allowed users.")]
        case .linear:
            [String(localized: "In Linear, open Settings → Account → Security & access and create a personal API key."),
             String(localized: "Paste it below. It is stored in the keychain and shared by all your bots."),
             String(localized: "Someone allowed comments the trigger on an issue assigned to you. Add their Linear user ids to the allowed users: a comment from someone not allowed gets no reply: it is listed under Ignored mentions in the bot, where you can allow them.")]
        }
    }
}
