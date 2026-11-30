import Foundation

#if DEBUG
    public extension JSApp {
        /// The three kinds of row the web apps' list draws: an official app with a
        /// server of its own, a static one, and one whose card asks for more access
        /// than this app gives a web page (ADR 0006, decision 1).
        ///
        /// On `JSApp` rather than on a screen's model, for the reason
        /// `RobotApp.preview` gives: Prefire copies each preview body into a
        /// generated file, where a leading-dot call resolves against the type
        /// expected there.
        static let previewCatalogue: [JSApp] = [previewTelepresence, previewHelloWorld, previewPuppet]

        static let previewTelepresence = JSApp(
            id: "pollen-robotics/telepresence",
            title: "Telepresence",
            summary: "See through the robot's eyes and talk through it",
            emoji: "📹",
            author: "pollen-robotics",
            likes: 40,
            sdk: .server("docker"),
            isOfficial: true
        )

        static let previewHelloWorld = JSApp(
            id: "tfrere/reachy-mini-sdkjs-demo-static",
            title: "Reachy Mini Hello World",
            summary: "Moves the antennas from a web page",
            emoji: "👋",
            author: "tfrere",
            likes: 12,
            sdk: .static
        )

        /// By the author the Python fixtures' Chess Coach has, so one hidden author
        /// shows in both lists.
        static let previewPuppet = JSApp(
            id: "someone/puppet-js",
            title: "Puppet",
            summary: "Records a pose and plays it back",
            emoji: "🎭",
            author: "someone",
            likes: 3,
            sdk: .static,
            declaredScopes: ["openid", "profile", "write-repos", "manage-repos"]
        )
    }
#endif
