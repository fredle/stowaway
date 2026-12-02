import SwiftUI

// The grown-ups check used on Easy (the mode for younger players) before
// Challenge a friend, the Themes paywall and Rediscover. It is the same sum as
// the one behind `FeedbackButton(grownUpsOnly: true)` (two two-digit numbers
// multiplied, from Feedback.gateNumbers / gatePasses), with the same strings.

/// The question itself. Calls `onPass` when answered correctly.
@MainActor
struct GrownUpsGateForm: View {
    let onPass: () -> Void
    @State private var gate = Feedback.gateNumbers()
    @State private var answer = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        Form {
            Section {
                Text("What is \(gate.0) × \(gate.1)?")
                TextField("Answer", text: $answer)
                    .keyboardType(.numberPad)
                    .focused($focused)
                    .onSubmit(check)
            } header: {
                Text("For grown-ups")
            } footer: {
                Text(wrong ? "That's not it. Here's another one." : "This is for grown-ups. Answer this first.")
            }
            Section {
                Button("Continue", action: check)
                    .disabled(answer.isEmpty)
            }
        }
        .onAppear { focused = true }
    }

    private func check() {
        if Feedback.gatePasses(gate.0, gate.1, answer) {
            onPass()
        } else {
            gate = Feedback.gateNumbers()
            answer = ""
            wrong = true
        }
    }
}

/// The check in its own sheet, for a button on a screen that stays put.
@MainActor
struct GrownUpsGateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onPass: () -> Void

    var body: some View {
        NavigationStack {
            GrownUpsGateForm(onPass: onPass)
                .navigationTitle("For grown-ups")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { dismiss() }
                    }
                }
        }
        .presentationDetents([.medium])
    }
}

/// Shows `content`, or on Easy the check first. Passing it once keeps the
/// content open for this visit (this view's lifetime) only. Use it as the
/// destination of a NavigationLink (the back button leaves) or, with
/// `inSheet`, as the content of a sheet (Cancel closes it).
@MainActor
struct GrownUpsGated<Content: View>: View {
    var inSheet = false
    @ViewBuilder let content: () -> Content
    @State private var passed = Difficulty.stored != .easy

    var body: some View {
        if passed {
            content()
        } else if inSheet {
            GrownUpsGateSheet(onPass: { passed = true })
        } else {
            GrownUpsGateForm(onPass: { passed = true })
                .navigationTitle("For grown-ups")
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
