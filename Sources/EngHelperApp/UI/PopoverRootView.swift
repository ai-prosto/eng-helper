import EngHelperKit
import SwiftUI
import UniformTypeIdentifiers

/// The popover's stacked zones (design D-04) behind a two-tab switch:
/// Words — the word field with the card or error under it, the
/// sentences zone and the saved list — and Review, the quiz. A bottom
/// row holds the export/import menu and its one-line result.
struct PopoverRootView: View {
    @ObservedObject var model: PopoverModel
    @ObservedObject var quiz: QuizModel
    @FocusState private var wordFieldFocused: Bool

    private var activeCount: Int {
        model.entries.filter { !$0.isMastered }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Zone", selection: $model.zone) {
                Text("Words").tag(PopoverModel.Zone.words)
                Text("Review (\(activeCount))").tag(PopoverModel.Zone.review)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            switch model.zone {
            case .words:
                wordsTab
            case .review:
                QuizView(model: quiz, activeCount: activeCount)
            }

            Divider()
            transferRow
        }
        .padding(12)
        .frame(width: 360)
        .onAppear {
            // Ready for typing on every open (BEH-15, design D-05).
            wordFieldFocused = model.zone == .words
            // The transfer message has now been seen; it may clear on
            // the next close.
            model.popoverDidDisplay()
        }
        .onChange(of: model.zone) { _, newZone in
            wordFieldFocused = newZone == .words
        }
    }

    @ViewBuilder
    private var wordsTab: some View {
        TextField("Type a word and press Enter", text: $model.input)
            .textFieldStyle(.roundedBorder)
            .focused($wordFieldFocused)
            .onSubmit {
                Task { await model.submit() }
            }

        if model.showAccessibilityHint {
            accessibilityHint
        }

        lookupZone

        Divider()
        SentencesView(text: $model.sentencesText) {
            model.readSentencesAloud()
        }
        Divider()
        VocabularyListView(entries: model.entries) { entry in
            model.show(entry)
        }
    }

    /// Export/import live at the bottom of either tab; the model keeps
    /// the one-line result because the panels close the transient
    /// popover.
    private var transferRow: some View {
        HStack(spacing: 6) {
            if let message = model.transferMessage {
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                Button("Export Vocabulary…") { runExportPanel() }
                Button("Import & Merge…") { runImportPanel() }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
    }

    private func runExportPanel() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "vocabulary.json"
        panel.title = "Export Vocabulary"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportVocabulary(to: url)
    }

    private func runImportPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.title = "Import & Merge Vocabulary"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importVocabulary(from: url)
    }

    /// One line with the Privacy pane button, shown while the
    /// Accessibility grant is missing (design D-08). Typed lookups
    /// keep working underneath it.
    private var accessibilityHint: some View {
        HStack(spacing: 6) {
            Text("Selection capture needs Accessibility access.")
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Button("Open Settings") {
                if let url = URL(
                    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
                ) {
                    NSWorkspace.shared.open(url)
                }
            }
            .controlSize(.small)
        }
        .font(.callout)
    }

    @ViewBuilder
    private var lookupZone: some View {
        switch model.phase {
        case .idle:
            EmptyView()
        case .loading:
            ProgressView()
                .controlSize(.small)
                .frame(maxWidth: .infinity, alignment: .center)
        case let .card(card):
            WordCardView(card: card) {
                model.replay()
            }
        case let .error(message):
            // One short line; nothing else changes (BEH-18, design D-18).
            Text(message)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }
}
