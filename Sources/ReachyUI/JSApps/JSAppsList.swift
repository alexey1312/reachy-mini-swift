import ReachyDesign
import ReachyKit
import ReachyWidgetUI
import SwiftUI

/// The Web apps section of the Apps tab, as the sections of the store's own `List`
/// (ADR 0006, decision 2).
///
/// **Never hidden.** When a condition is missing, a card at the top says which one and
/// offers the one step that fixes it. The list stays under it, so a reader without a
/// robot on Hugging Face still sees what they would get.
struct JSAppsList: View {
    let model: JSAppsModel
    let apps: [JSApp]
    /// The app whose open is under way, before the cover is up.
    var opening: JSApp?
    let fix: (JSAppsAccess.Missing) -> Void
    let select: (JSApp) -> Void
    let open: (JSApp) -> Void
    let showHiddenAuthors: () -> Void

    var body: some View {
        // Nothing at all until the agreement: the notice is over the list, and it is
        // what tells the reader about the sign-in.
        if !model.showsNotice {
            if let access = model.access, let missing = access.missing {
                JSAppsAccessCard(access: access, missing: missing) { fix(missing) }
            }
            if let error = model.lastError, !model.apps.isEmpty {
                Section { ReachyErrorRow(error) }
            }
            let official = apps.filter(\.isOfficial)
            let community = apps.filter { !$0.isOfficial }
            if !official.isEmpty {
                section(.reachy("Official"), official, isFirst: true)
            }
            if !community.isEmpty {
                section(.reachy("Community"), community, isFirst: official.isEmpty)
            }
            if model.hidesSomeApps {
                hiddenAuthors
            }
        }
    }

    /// What the list is, in front of the first group: it says the same of both.
    private func section(_ title: LocalizedStringResource, _ apps: [JSApp], isFirst: Bool) -> some View {
        Section {
            ForEach(apps) { app in
                JSAppRow(
                    app: app,
                    canOpen: model.canOpen && opening == nil,
                    isOpening: opening?.id == app.id,
                    select: { select(app) },
                    open: { open(app) }
                )
                .contextMenu {
                    AppModerationActions(app: app, moderation: model.moderation)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: Space.sm) {
                if isFirst {
                    Text(.reachy("These open on this device and control Reachy through Hugging Face."))
                        .font(Typography.footer)
                        // A header is secondary already, and `.secondary` inside it
                        // resolves one step fainter.
                        .foregroundStyle(Color.secondary)
                        .textCase(nil)
                }
                Text(title)
            }
        }
    }

    private var hiddenAuthors: some View {
        Section {
            Button(action: showHiddenAuthors) {
                Label(.reachy("Hidden authors"), systemImage: AppModerationActions.hideSymbol)
            }
        } footer: {
            Text(.reachy("Apps by authors you hid are left out of this list."))
        }
    }
}

/// One web app. The row opens its page, and the button opens the app.
struct JSAppRow: View {
    let app: JSApp
    var canOpen = true
    var isOpening = false
    let select: () -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Button(action: select) {
                HStack(spacing: Space.md) {
                    AppArtworkTile(artwork: AppArtwork(app: app))
                    details
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            trailing
        }
        .padding(.vertical, Space.xs)
    }

    private var details: some View {
        // Optical: the store row's own stack (`AppStoreRow`).
        // swiftlint:disable:next raw_spacing
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: Space.xs) {
                Text(verbatim: app.title)
                    .font(Typography.rowTitle)
                    .lineLimit(1)
                if app.isOfficial {
                    Image(systemName: "checkmark.seal.fill")
                        .font(Typography.status)
                        .foregroundStyle(.tint)
                        .accessibilityLabel(.reachy("Official"))
                }
            }
            if let summary = app.summary {
                Text(verbatim: summary)
                    .font(Typography.subtitle)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            footnote
                .font(Typography.status)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var footnote: some View {
        if app.needsMoreThanSignIn {
            Text(.reachy("Asks to change your repositories"))
        } else {
            let likes = app.likes > 0 ? "♥ \(app.likes)" : nil
            Text(verbatim: [app.author, likes].compactMap(\.self).joined(separator: " · "))
        }
    }

    @ViewBuilder
    private var trailing: some View {
        if isOpening {
            ProgressView()
                .controlSize(.small)
        } else if app.needsMoreThanSignIn {
            if let url = app.cardURL {
                Link(destination: url) {
                    Image(systemName: "arrow.up.forward.square")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(.reachy("View on Hugging Face"))
            }
        } else {
            Button(action: open) {
                Text(.reachy("Open"))
                    .fontWeight(.semibold)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(!canOpen)
        }
    }
}

/// What is still missing, with the one thing to do next.
struct JSAppsAccessCard: View {
    let access: JSAppsAccess
    let missing: JSAppsAccess.Missing
    let fix: () -> Void

    var body: some View {
        Section {
            row(.reachy("Hugging Face account"), access.accountCaption, isMet: access.account == .signedIn)
            row(.reachy("This robot"), access.robotLinkCaption, isMet: robotIsLinked)
            row(.reachy("Remote access"), access.remoteAccessCaption, isMet: remoteIsOn)
            if let action {
                ReachyActionButton(fullWidth: true, action: fix) {
                    Text(action)
                }
                .buttonBorderShape(.capsule)
                .listRowSeparator(.hidden)
            }
        } header: {
            Text(.reachy("Before you open a web app"))
        } footer: {
            Text(.reachy("Web apps reach Reachy through Hugging Face, even when you are on the same Wi-Fi."))
        }
    }

    /// `nil` is a reading nobody has, and it carries neither mark.
    private var robotIsLinked: Bool? {
        access.robotLink == .unknown ? nil : access.robotLink == .linked
    }

    private var remoteIsOn: Bool? {
        access.remoteAccess == .unknown ? nil : access.remoteAccess == .on
    }

    private var action: LocalizedStringResource? {
        switch missing {
        case .account: .reachy("Sign in with Hugging Face")
        case .robotLink: .reachy("Link this robot")
        case .remoteAccess: .reachy("Check the robot's Wi-Fi")
        case .nothingToDo: nil
        }
    }

    private func row(
        _ title: LocalizedStringResource,
        _ caption: LocalizedStringResource,
        isMet: Bool?
    ) -> some View {
        Label {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .fontWeight(isMet == false ? .semibold : .regular)
                Text(caption)
                    .font(Typography.status)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            switch isMet {
            case true?:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.tint)
            case false?:
                Image(systemName: "exclamationmark.circle").foregroundStyle(Tone.warning.style)
            case nil:
                Image(systemName: "questionmark.circle").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
