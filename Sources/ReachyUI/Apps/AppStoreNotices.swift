import ReachyDesign
import ReachyKit
import SwiftUI

// What the store says above and over its list, and the menu that narrows it. Out of
// `AppStoreScreen`, which is near SwiftLint's file limit.

/// Discover with no Hub behind it.
///
/// The robot searches Hugging Face with its own token, and a robot with none
/// gets the handful of curated apps instead of the whole catalogue. Showing that
/// list would be showing a store that is quietly missing most of itself, so the
/// section asks for the link that fixes it. Installed apps are untouched — they
/// are on the robot already.
///
/// The button opens the account sheet, where linking is a step somebody takes:
/// nothing here sends a token to the robot (`readRobotHFLink`).
struct AppStoreSignInGate: View {
    let signIn: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(.reachy("Link Reachy Mini to browse apps"), systemImage: "person.crop.circle.badge.exclamationmark")
        } description: {
            Text(.reachy(
                // swiftlint:disable:next line_length
                "The robot searches Hugging Face with its own account, and it is not signed in. Installed apps keep working."
            ))
        } actions: {
            Button(.reachy("Link Reachy Mini"), action: signIn)
        }
    }
}

/// The way to the list of hidden authors — from Discover's own row and from the
/// filter menu, one definition so the two cannot drift.
struct HiddenAuthorsButton: View {
    @Binding var isPresented: Bool

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Label(.reachy("Hidden authors"), systemImage: AppModerationActions.hideSymbol)
        }
    }
}

/// One menu holding two inline `Picker`s, which is what buys the checkmarks,
/// the VoiceOver wording and the platform's own menu chrome for free. A pair of
/// hand-rolled rows would have to earn each of those back.
struct AppStoreFilterMenu: View {
    @Bindable var model: AppStoreModel
    @Binding var showsHiddenAuthors: Bool

    var body: some View {
        Menu {
            Picker(.reachy("Show"), selection: $model.scope) {
                ForEach(scopes) { scope in
                    Label(scope.title, systemImage: scope.symbol).tag(scope)
                }
            }
            .pickerStyle(.inline)

            Picker(.reachy("Sort by"), selection: $model.sort) {
                ForEach(sorts) { sort in
                    Label(sort.title, systemImage: sort.symbol).tag(sort)
                }
            }
            .pickerStyle(.inline)

            // Whenever anybody is hidden, not only while Discover is hiding one of
            // their apps: the way back must not depend on the catalogue's mood.
            if !model.moderation.hiddenAuthors.isEmpty {
                Section { HiddenAuthorsButton(isPresented: $showsHiddenAuthors) }
            }
        } label: {
            Label(
                .reachy("Filter and sort"),
                systemImage: model.isFiltering
                    ? "line.3.horizontal.decrease.circle.fill"
                    : "line.3.horizontal.decrease.circle"
            )
        }
        .help(Text(.reachy("Filter and sort")))
    }

    private var scopes: [AppStoreModel.Scope] {
        model.shownSection == .webApps ? AppStoreModel.Scope.webApps : AppStoreModel.Scope.allCases
    }

    private var sorts: [AppStoreModel.Sort] {
        model.shownSection == .webApps ? AppStoreModel.Sort.webApps : AppStoreModel.Sort.allCases
    }
}

/// Why this store has no Installed section and no Remove button: over the
/// relay the robot installs and starts by name and says nothing else about its
/// apps. Said once at the top, where the missing segment would have been,
/// rather than discovered one disabled control at a time.
struct AppStoreRelayNotice: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(.reachy("Over Hugging Face"))
                    .font(Typography.subtitle.weight(.semibold))
                Text(.reachy(
                    // swiftlint:disable:next line_length
                    "Install and start apps from here. What is installed, updates and removal need the robot's own network."
                ))
                .font(Typography.status)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.tint)
        }
    }
}

/// A relay session holds the same lock a local app does, and the user cannot
/// take it back from here — saying so beats a disabled button with no reason.
struct AppStoreRemoteSessionNotice: View {
    let holder: String?

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(.reachy("In use remotely"))
                    .font(Typography.subtitle.weight(.semibold))
                Text(
                    holder
                        .map { String(localized: .reachy("\($0) is driving this robot over Hugging Face.")) }
                        ?? String(localized: .reachy("Someone is driving this robot over Hugging Face."))
                )
                .font(Typography.status)
                .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .foregroundStyle(.tint)
        }
    }
}
