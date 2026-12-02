import SwiftUI
import UIKit

/// One photo of a section as a cropped thumbnail. The caller sets the size.
@MainActor
struct RediscoverThumbView: View {
    let photos: RediscoverPhotos
    let index: Int
    /// Target side in points; the request is made in pixels.
    let side: CGFloat
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?

    var body: some View {
        Theme.border
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: photos.identifier(at: index)) {
                image = await photos.thumbnail(at: index, side: side * displayScale)
            }
            .accessibilityHidden(true)
    }
}

/// Rediscover: the player's own photos by section. Never paywalled.
@MainActor
struct RediscoverView: View {
    @EnvironmentObject private var library: PhotoLibrary
    @EnvironmentObject private var themes: ThemeModel
    @StateObject private var model: RediscoverModel

    init(model: RediscoverModel? = nil) {
        _model = StateObject(wrappedValue: model ?? RediscoverModel())
    }

    private var accessOK: Bool { library.access == .granted || library.access == .limited }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                Text("rediscover.subtitle")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                content
            }
            .padding(Theme.padding)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(Text("rediscover.title"))
        .navigationBarTitleDisplayMode(.inline)
        // Label sections fill up while the photo index scans, so refresh as it advances.
        // Nothing is fetched before the player has allowed access (a fetch would raise the system prompt).
        .task(id: "\(library.access)-\(themes.scanned / 25)") {
            if accessOK { await model.refresh() }
        }
    }

    @ViewBuilder
    private var content: some View {
        if accessOK || !model.sections.isEmpty {
            if model.sections.isEmpty {
                if model.loaded {
                    Text("rediscover.empty")
                        .foregroundStyle(Theme.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ProgressView().tint(Theme.accent).padding(.top, 24)
                }
            }
            ForEach(model.sections) { info in
                NavigationLink {
                    RediscoverSectionView(info: info)
                } label: {
                    RediscoverRow(info: info)
                }
                .buttonStyle(.plain)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                if library.access == .denied {
                    Text("noaccess.body")
                        .foregroundStyle(Theme.secondary)
                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        Text("noaccess.button")
                    }
                    .buttonStyle(Theme.PrimaryButtonStyle())
                } else {
                    Button {
                        Task { await library.requestAccess() }
                    } label: {
                        Text("rediscover.allow")
                    }
                    .buttonStyle(Theme.PrimaryButtonStyle())
                }
            }
        }
    }
}

/// A section in the list: cover photo, name and count.
@MainActor
struct RediscoverRow: View {
    let info: RediscoverSectionInfo

    var body: some View {
        HStack(spacing: 14) {
            RediscoverThumbView(photos: info.photos, index: 0, side: 72)
                .frame(width: 72, height: 72)
                .clipShape(RoundedCornerShape(radius: 10))
            VStack(alignment: .leading, spacing: 4) {
                Label(LocalizedStringKey(info.section.nameKey), systemImage: info.section.symbol)
                    .font(.headline)
                    .foregroundStyle(Theme.text)
                Text(Theme.plural("rediscover.count", info.count))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Theme.secondary)
                .accessibilityHidden(true)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct RoundedCornerShape: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
    }
}

/// One section: a lazy photo grid (On this day under year headers), a viewer
/// and the "Hunt in these photos" button.
@MainActor
struct RediscoverSectionView: View {
    @EnvironmentObject private var session: GameSession
    @EnvironmentObject private var purchases: Store
    let info: RediscoverSectionInfo

    private struct YearGroup: Identifiable {
        let year: Int?
        let range: Range<Int>
        var id: Int { range.lowerBound }
    }

    private struct ViewerStart: Identifiable {
        let index: Int
        var id: Int { index }
    }

    @Environment(\.displayScale) private var displayScale
    @State private var groups: [YearGroup] = []
    @State private var viewer: ViewerStart?

    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 3)]

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                Text(Theme.plural("rediscover.count", info.count))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    Task { await hunt() }
                } label: {
                    Label("rediscover.hunt", systemImage: "sparkle.magnifyingglass")
                }
                .buttonStyle(Theme.PrimaryButtonStyle())
                .disabled(info.section.huntTheme != nil && info.count < RediscoverModel.minimumForHunt)
            }
            .padding(.horizontal, Theme.padding)
            .padding(.vertical, 8)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(groups) { group in
                        if let year = group.year {
                            Text(verbatim: String(year))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(Theme.accent)
                                .padding(.leading, 4)
                                .padding(.top, 8)
                        }
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(group.range, id: \.self) { index in
                                Button {
                                    viewer = ViewerStart(index: index)
                                } label: {
                                    RediscoverThumbView(photos: info.photos, index: index, side: 130)
                                        .aspectRatio(1, contentMode: .fit)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(dateText(index)))
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .navigationTitle(Text(LocalizedStringKey(info.section.nameKey)))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            groups = makeGroups()
            info.photos.prefetch(side: 130 * displayScale)
        }
        .fullScreenCover(item: $viewer) { start in
            RediscoverViewer(photos: info.photos, start: start.index)
        }
    }

    private func dateText(_ index: Int) -> String {
        guard let date = info.photos.date(at: index) else { return "" }
        return date.formatted(date: .long, time: .omitted)
    }

    /// Starts the matching themed game through the usual gate; Recent plays the mixed game.
    private func hunt() async {
        if let theme = info.section.huntTheme {
            await purchases.play(theme, isDailyHunt: false, in: session)
        } else {
            await session.start()
        }
    }

    /// On this day groups by year (the photos are newest first, so each year is one run).
    private func makeGroups() -> [YearGroup] {
        let count = info.count
        guard count > 0 else { return [] }
        guard info.section == .onThisDay else { return [YearGroup(year: nil, range: 0..<count)] }
        var out: [YearGroup] = []
        var start = 0
        var current = info.photos.year(at: 0)
        for index in 1..<max(count, 1) where info.photos.year(at: index) != current {
            out.append(YearGroup(year: current, range: start..<index))
            start = index
            current = info.photos.year(at: index)
        }
        out.append(YearGroup(year: current, range: start..<count))
        return out
    }
}

/// Full-screen viewer: swipe between photos, pinch to zoom, the date as caption.
@MainActor
struct RediscoverViewer: View {
    @Environment(\.dismiss) private var dismiss
    let photos: RediscoverPhotos
    @State private var position: Int?

    init(photos: RediscoverPhotos, start: Int) {
        self.photos = photos
        _position = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(0..<photos.count, id: \.self) { index in
                        RediscoverViewerPage(photos: photos, index: index)
                            .containerRelativeFrame(.horizontal)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $position)
            .scrollIndicators(.hidden)
            .ignoresSafeArea()
        }
        .overlay(alignment: .topTrailing) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.black.opacity(0.5))
                    .padding(12)
            }
            .accessibilityLabel(Text("Close"))
        }
        .overlay(alignment: .bottom) {
            if let date = photos.date(at: position ?? 0) {
                Text(date, format: .dateTime.day().month(.wide).year())
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.5), in: Capsule())
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
    }
}

@MainActor
private struct RediscoverViewerPage: View {
    let photos: RediscoverPhotos
    let index: Int
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                RediscoverZoomImage(image: image)
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: photos.identifier(at: index)) {
            image = await photos.large(at: index)
        }
    }
}

/// A photo in a pinch-to-zoom, drag-to-pan scroll view; double tap zooms.
private struct RediscoverZoomImage: UIViewRepresentable {
    let image: UIImage

    final class FitScrollView: UIScrollView {
        var onLayout: (@MainActor () -> Void)?

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout?()
        }
    }

    @MainActor final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func layout(in scroll: UIScrollView) {
            guard scroll.zoomScale == 1 else { return }
            imageView.frame = CGRect(origin: .zero, size: scroll.bounds.size)
            scroll.contentSize = scroll.bounds.size
        }

        @objc func doubleTapped(_ gesture: UITapGestureRecognizer) {
            guard let scroll = gesture.view as? UIScrollView else { return }
            if scroll.zoomScale > 1 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FitScrollView {
        let scroll = FitScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.bouncesZoom = true
        scroll.showsHorizontalScrollIndicator = false
        scroll.showsVerticalScrollIndicator = false
        scroll.backgroundColor = .clear
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.delegate = context.coordinator
        let imageView = context.coordinator.imageView
        imageView.contentMode = .scaleAspectFit
        imageView.image = image
        scroll.addSubview(imageView)
        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        doubleTap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(doubleTap)
        let coordinator = context.coordinator
        scroll.onLayout = { [weak coordinator, weak scroll] in
            if let coordinator, let scroll { coordinator.layout(in: scroll) }
        }
        return scroll
    }

    func updateUIView(_ uiView: FitScrollView, context: Context) {
        if context.coordinator.imageView.image !== image {
            context.coordinator.imageView.image = image
        }
    }
}
