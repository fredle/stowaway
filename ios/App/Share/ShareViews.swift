import SwiftUI
import UIKit

/// The message that goes with a challenge link. It is left out of "Copy" (and
/// AirDrop and Reading List), so the clipboard holds the link alone. With the
/// text and the link both on the clipboard, pasting into a browser gave the
/// message glued to the link ("...photos. https://..."), which opens nothing.
final class ShareMessageSource: NSObject, UIActivityItemSource {
    private let text: String

    init(text: String) {
        self.text = text
        super.init()
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        text
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        switch activityType {
        case .some(.copyToPasteboard), .some(.airDrop), .some(.addToReadingList):
            return nil
        default:
            return text
        }
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String {
        text
    }
}

/// Presents the system share sheet from the top-most view controller.
@MainActor
enum ShareActivity {
    static func present(text: String, urlString: String) {
        // Without a valid link there is nothing to share.
        guard let url = URL(string: urlString) else { return }
        let items: [Any] = [ShareMessageSource(text: text), url]
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        let window = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first
        guard var top = window?.rootViewController else { return }
        while let presented = top.presentedViewController { top = presented }
        let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
        controller.popoverPresentationController?.sourceView = top.view
        top.present(controller, animated: true)
    }
}

/// "Challenge a friend": explains the upload the first time, uploads the
/// finished round, then opens the share sheet.
@MainActor
struct ChallengeButtonView: View {
    let round: PreparedRound
    /// The player's own find time, nil when the creature was not found.
    let foundSeconds: Double?
    /// Lets a screen with many buttons share one pass of the grown-ups check.
    var gatePassed: Binding<Bool>? = nil

    @EnvironmentObject private var book: ShareBook
    @State private var localGatePassed = false
    @State private var showGate = false
    @State private var working = false
    @State private var showExplainer = false
    @State private var errorText: String?
    @State private var existing: ShareEntry?

    var body: some View {
        VStack(spacing: 6) {
            Button {
                tapped()
            } label: {
                HStack(spacing: 8) {
                    if working {
                        ProgressView().tint(Theme.text)
                        Text("share.uploading")
                    } else {
                        Image(systemName: "square.and.arrow.up")
                        Text("share.challenge")
                    }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(Theme.SecondaryButtonStyle())
            .disabled(working)

            if let errorText = errorText {
                Text(errorText)
                    .font(.footnote)
                    .foregroundStyle(Theme.miss)
                    .multilineTextAlignment(.center)
            }
        }
        .sheet(isPresented: $showGate) {
            GrownUpsGateSheet {
                passed.wrappedValue = true
                showGate = false
                proceed()
            }
            .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showExplainer) {
            ShareExplainerView(initialName: ShareClient.firstName,
                               onContinue: { name in
                                   ShareClient.firstName = name
                                   ShareClient.explainerSeen = true
                                   showExplainer = false
                                   upload()
                               },
                               onCancel: { showExplainer = false })
        }
    }

    private var passed: Binding<Bool> { gatePassed ?? $localGatePassed }

    private func tapped() {
        // On Easy (younger players) sharing needs the grown-ups check first.
        if Difficulty.stored == .easy && !passed.wrappedValue {
            showGate = true
            return
        }
        proceed()
    }

    private func proceed() {
        if let entry = existing {
            present(entry)
        } else if ShareClient.explainerSeen {
            upload()
        } else {
            showExplainer = true
        }
    }

    private func present(_ entry: ShareEntry) {
        let name = Theme.loc(round.target.species.nameKey)
        ShareActivity.present(text: Theme.format("share.message", name), urlString: entry.url)
    }

    private func upload() {
        guard !working else { return }
        working = true
        errorText = nil
        let round = self.round
        let species = round.target.species
        let name = ShareClient.firstName
        let seconds = foundSeconds
        let lang = Bundle.main.preferredLocalizations.first ?? "en"
        let title = Theme.format("share.teaserTitle", Theme.loc(species.nameKey))
        Task {
            let result = await Task.detached(priority: .userInitiated) {
                ShareRender.makePayload(image: round.image, target: round.target,
                                        pixelWidth: round.pixelWidth, pixelHeight: round.pixelHeight,
                                        senderName: name, senderSeconds: seconds, lang: lang,
                                        title: title, brand: "Stowaway Hunt")
            }.value
            guard case .success(let payload) = result else {
                errorText = ShareError.render.userMessage
                working = false
                return
            }
            do {
                let created = try await ShareClient.create(image: payload.image, teaser: payload.teaser, meta: payload.meta)
                let entry = book.add(created: created, species: species.id, thumbnail: payload.thumbnail)
                ShareClient.markChallengeSeen()
                existing = entry
                working = false
                present(entry)
            } catch {
                errorText = ShareError.from(error).userMessage
                working = false
            }
        }
    }
}

/// First-time sheet: what is uploaded, and an optional first name.
@MainActor
struct ShareExplainerView: View {
    let onContinue: (String) -> Void
    let onCancel: () -> Void
    @State private var name: String

    init(initialName: String, onContinue: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onContinue = onContinue
        self.onCancel = onCancel
        _name = State(initialValue: initialName)
    }

    private func point(_ key: String, _ symbol: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(Theme.accent)
                .frame(width: 26)
                .accessibilityHidden(true)
            Text(LocalizedStringKey(key))
                .font(.body)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("share.challenge")
                    .font(.title2.weight(.bold))
                Text("share.explainer.intro")
                    .foregroundStyle(Theme.secondary)
                point("share.explainer.p1", "photo")
                point("share.explainer.p2", "location.slash")
                point("share.explainer.p3", "clock")
                point("share.explainer.p4", "person.2")
                VStack(alignment: .leading, spacing: 4) {
                    TextField("share.name.placeholder", text: $name)
                        .textFieldStyle(.roundedBorder)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .onChange(of: name) { _, newValue in
                            if newValue.count > 24 { name = String(newValue.prefix(24)) }
                        }
                    Text("share.name.hint")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                .padding(.top, 4)
                Button {
                    onContinue(name)
                } label: {
                    Text("share.explainer.continue")
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
                Button {
                    onCancel()
                } label: {
                    Text("Cancel")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(Theme.SecondaryButtonStyle())
            }
            .padding(Theme.padding * 1.25)
        }
        .background(Theme.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
    }
}

/// The sender's challenges with their results.
@MainActor
struct MyChallengesView: View {
    @EnvironmentObject private var book: ShareBook
    @State private var pendingDelete: ShareEntry?
    @State private var deleteError: String?
    @State private var name = ShareClient.firstName

    var body: some View {
        List {
            Section {
                TextField("share.name.placeholder", text: $name)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .onChange(of: name) { _, newValue in
                        if newValue.count > 24 { name = String(newValue.prefix(24)) }
                        ShareClient.firstName = name
                    }
                    .listRowBackground(Theme.card)
            } footer: {
                Text("share.name.hint")
            }
            if book.entries.isEmpty {
                Text("challenges.empty")
                    .foregroundStyle(Theme.secondary)
                    .listRowBackground(Theme.card)
            }
            ForEach(book.entries) { entry in
                row(entry)
                    .listRowBackground(Theme.card)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) {
                            pendingDelete = entry
                        } label: {
                            Label("challenges.delete", systemImage: "trash")
                        }
                    }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("home.challenges")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await book.refreshAll() }
        .task { await book.refreshAll() }
        .confirmationDialog("challenges.delete.title",
                            isPresented: Binding(get: { pendingDelete != nil },
                                                 set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible,
                            presenting: pendingDelete) { entry in
            Button("challenges.delete", role: .destructive) {
                Task {
                    do {
                        try await book.delete(entry)
                    } catch {
                        deleteError = ShareError.from(error).userMessage
                    }
                }
            }
            Button("quit.keep", role: .cancel) {}
        } message: { _ in
            Text("challenges.delete.message")
        }
        .alert("challenges.delete.error",
               isPresented: Binding(get: { deleteError != nil }, set: { if !$0 { deleteError = nil } })) {
            Button("common.ok", role: .cancel) {}
        } message: {
            Text(deleteError ?? "")
        }
    }

    private func row(_ entry: ShareEntry) -> some View {
        let detail = book.details[entry.id]
        let species = Species.all.first(where: { $0.id == entry.species })
        let speciesName = species.map { Theme.loc($0.nameKey) } ?? entry.species
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Group {
                    if let image = book.thumbnail(for: entry) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        Theme.border
                    }
                }
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(speciesName)
                        .font(.headline)
                    Text(RelativeDateTimeFormatter().localizedString(for: entry.createdAt, relativeTo: Date()))
                        .font(.footnote)
                        .foregroundStyle(Theme.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    ShareActivity.present(text: Theme.format("share.message", speciesName), urlString: entry.url)
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.headline)
                        .frame(width: 40, height: 40)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(Text("challenges.share"))
            }
            if let detail = detail, detail.reported {
                Label("challenges.reported", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.miss)
            }
            if let detail = detail, detail.loaded, !detail.results.isEmpty {
                ForEach(Array(detail.results.enumerated()), id: \.offset) { _, result in
                    Text(resultLine(result))
                        .font(.subheadline)
                        .foregroundStyle(result.found ? Theme.accent : Theme.secondary)
                }
            } else if let detail = detail, detail.loaded {
                Text("challenges.noResults")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    private func resultLine(_ result: ShareDetailResult) -> String {
        let who = result.name.isEmpty ? Theme.loc("challenges.someone") : result.name
        if result.found {
            return Theme.format("challenges.found", who, result.seconds)
        }
        return Theme.format("challenges.missed", who)
    }
}
