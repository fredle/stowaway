import SwiftUI

@MainActor
struct CollectionGridView: View {
    @EnvironmentObject private var store: GameStore

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 14)], spacing: 14) {
                ForEach(Species.all) { species in
                    CreatureCardView(species: species, count: store.found[species.id] ?? 0)
                }
            }
            .padding(Theme.padding)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle("home.collection")
        .navigationBarTitleDisplayMode(.inline)
    }
}

@MainActor
struct CreatureCardView: View {
    let species: Species
    let count: Int

    var body: some View {
        VStack(spacing: 8) {
            Image(uiImage: CreatureArt.image(species: species, side: 120, silhouette: count == 0))
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 120, maxHeight: 120)
                .padding(10)
                .frame(maxWidth: .infinity)
                .background(Theme.border.opacity(0.7), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            Text(LocalizedStringKey(species.nameKey))
                .font(.headline)
                .foregroundStyle(count == 0 ? Theme.secondary : Theme.text)
            Text(count == 0 ? Theme.loc("collection.unfound") : Theme.format("collection.count", count))
                .font(.caption)
                .foregroundStyle(count == 0 ? Theme.secondary : Theme.accent)
                .multilineTextAlignment(.center)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
