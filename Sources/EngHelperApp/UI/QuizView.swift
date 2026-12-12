import EngHelperKit
import SwiftUI

/// The Review tab: start a session over the newest active words,
/// answer four-gloss questions with instant feedback, end on a short
/// summary. All state lives in `QuizModel`, so an accidental popover
/// close never loses the run.
struct QuizView: View {
    @ObservedObject var model: QuizModel
    /// Active (not yet mastered) words, for the idle line.
    let activeCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch model.phase {
            case .idle:
                idleZone
            case let .unavailable(message):
                Text(message)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button("Back") { model.finish() }
                    .controlSize(.small)
            case let .question(question, index, total):
                questionZone(question, index: index, total: total, picked: nil)
            case let .answered(question, index, total, picked):
                questionZone(question, index: index, total: total, picked: picked)
            case let .summary(correct, wrong, newlyMastered):
                summaryZone(correct: correct, wrong: wrong, newlyMastered: newlyMastered)
            }
        }
        .onAppear {
            // "Add a few more words" must not outlive its cause: coming
            // back to the tab re-offers Start, which re-evaluates.
            if case .unavailable = model.phase {
                model.finish()
            }
        }
    }

    private var idleZone: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Review")
                .font(.headline)
            Text(
                activeCount == 0
                    ? "No words to review yet — look something up first."
                    : "\(activeCount) word\(activeCount == 1 ? "" : "s") in rotation."
            )
            .foregroundStyle(.secondary)
            .font(.callout)
            Button("Start quiz") { model.start() }
                .disabled(activeCount == 0)
        }
    }

    private func questionZone(
        _ question: QuizQuestion,
        index: Int,
        total: Int,
        picked: Int?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Word \(index + 1) of \(total)")
                .font(.callout)
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Text(question.word)
                    .font(.title3)
                    .fontWeight(.semibold)
                Button {
                    model.replay()
                } label: {
                    Image(systemName: "speaker.wave.2")
                }
                .buttonStyle(.borderless)
                .help("Hear the word again")
            }

            ForEach(question.options.indices, id: \.self) { option in
                optionButton(question, option: option, picked: picked)
            }

            if picked != nil {
                if model.saveFailed {
                    // One short line (design D-18): the answer counted,
                    // but its review state never reached the disk.
                    Text("Couldn't save progress")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .lineLimit(1)
                }
                Button("Next") { model.next() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func optionButton(
        _ question: QuizQuestion,
        option: Int,
        picked: Int?
    ) -> some View {
        Button {
            model.answer(option)
        } label: {
            HStack(spacing: 6) {
                Text(question.options[option])
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let picked {
                    if option == question.correctIndex {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else if option == picked {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .disabled(picked != nil)
    }

    private func summaryZone(
        correct: Int,
        wrong: Int,
        newlyMastered: [String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Session done")
                .font(.headline)
            Text("\(correct) correct, \(wrong) wrong")
                .foregroundStyle(.secondary)
            if model.saveFailed {
                // Enter on Next can skip the per-question warning, so
                // the summary repeats it for the whole session.
                Text("Some answers were not saved")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .lineLimit(1)
            }
            if !newlyMastered.isEmpty {
                Text("Mastered: \(newlyMastered.joined(separator: ", "))")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Button("Done") { model.finish() }
        }
    }
}
