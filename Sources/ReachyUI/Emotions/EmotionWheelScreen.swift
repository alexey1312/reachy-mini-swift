import ReachyDesign
import ReachyKit
import ReachyWidgetUI
import SwiftUI

/// Pollen's emotions library as a wheel: tap a feeling, and Reachy plays one of its
/// moves. Pushed from the Moves screen, as the soundboard is.
struct EmotionWheelScreen: View {
    let session: RobotSession

    @Environment(\.reachyPreviewMode) private var previewMode
    @State private var model: EmotionWheelModel

    init(session: RobotSession, model: EmotionWheelModel? = nil) {
        self.session = session
        _model = State(initialValue: model ?? EmotionWheelModel(session: session))
    }

    var body: some View {
        Form {
            if !session.isAwake {
                Section {
                    AsleepBanner(session: session)
                }
            }
            if let grouping = model.grouping {
                if grouping.isEmpty {
                    EmptyListView(.reachy("No moves"))
                        .listRowBackground(Color.clear)
                } else {
                    wheelSection(grouping)
                    gesturesSection(grouping)
                }
            }
            if let failure = model.loadFailure {
                Section {
                    ReachyErrorRow(failure)
                }
            }
            if let failure = model.failure {
                Section {
                    ReachyErrorRow(failure)
                }
            }
        }
        .formStyle(.grouped)
        .readablePage()
        .contentLoading(isPresented: model.isLoading, title: .reachy("Calibrating robot feelings…"))
        .navigationTitle(.reachy("Emotions"))
        .safeAreaInset(edge: .bottom) {
            if let activity = session.moveActivity {
                MoveActivityBar(activity: activity) {
                    Task { await model.stop(session: session) }
                }
            }
        }
        .task {
            guard !previewMode else { return }
            await model.load(session: session)
        }
    }

    private func wheelSection(_ grouping: EmotionCatalogue.Grouping) -> some View {
        Section {
            EmotionWheel(
                grouping: grouping,
                isEnabled: model.playsAreEnabled(session),
                lastPlayed: model.lastPlayed,
                playing: EmotionCatalogue.cell(playing: session.currentMove)
            ) { cell in
                Task { await model.play(cell, session: session) }
            }
            .frame(maxWidth: Metrics.readableForm)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        } footer: {
            Text(.reachy("Each feeling plays one of its moves at random. The strongest are nearest the centre."))
        }
    }

    @ViewBuilder
    private func gesturesSection(_ grouping: EmotionCatalogue.Grouping) -> some View {
        if !grouping.gestures.isEmpty {
            Section {
                ForEach(grouping.gestures, id: \.self) { move in
                    Button(MovesModel.displayName(move)) {
                        Task { await model.play(move: move, session: session) }
                    }
                    .disabled(!model.playsAreEnabled(session))
                }
            } header: {
                Text(.reachy("Gestures"))
            }
        }
    }
}
