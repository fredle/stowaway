import UIKit

/// Everything that goes to the server for one challenge, already encoded.
struct ShareUploadPayload {
    let image: Data
    let teaser: Data
    let meta: Data
    let thumbnail: Data?
}

/// Image encoding and teaser rendering. Plain functions, safe off the main thread.
enum ShareRender {
    /// Builds the JPEGs and the meta JSON. Call from a detached task.
    static func makePayload(image: UIImage, target: HiddenTarget, pixelWidth: Int, pixelHeight: Int,
                            senderName: String, senderSeconds: Double?, lang: String,
                            title: String, brand: String) -> UploadResult {
        let longest = max(pixelWidth, pixelHeight)
        let limit = GameRules.maxSide
        var source = image
        var scale = 1.0
        if longest > limit {
            scale = Double(limit) / Double(longest)
            source = resized(image, to: CGSize(width: (Double(pixelWidth) * scale).rounded(),
                                               height: (Double(pixelHeight) * scale).rounded()))
        }
        guard let jpeg = encode(source, qualities: [0.85, 0.7, 0.55], maxBytes: 2_000_000) else { return .failure }
        let teaserImage = renderTeaser(photo: source, species: target.species, title: title, brand: brand)
        guard let teaser = encode(teaserImage, qualities: [0.85, 0.7, 0.5], maxBytes: 600_000) else { return .failure }

        let width = Int((Double(pixelWidth) * scale).rounded())
        let height = Int((Double(pixelHeight) * scale).rounded())
        var meta: [String: Any] = [
            "species": target.species.id,
            "x": target.x * scale,
            "y": target.y * scale,
            "radius": target.radius * scale,
            "width": width,
            "height": height,
            "lang": lang,
        ]
        let name = ShareClient.cleanName(senderName)
        if !name.isEmpty { meta["senderName"] = name }
        if let seconds = senderSeconds {
            meta["senderSeconds"] = seconds
        } else {
            meta["senderSeconds"] = NSNull()
        }
        guard let metaData = try? JSONSerialization.data(withJSONObject: meta) else { return .failure }

        let thumb = thumbnail(source, centreX: target.x * scale, centreY: target.y * scale)
        return .success(ShareUploadPayload(image: jpeg, teaser: teaser, meta: metaData, thumbnail: thumb))
    }

    enum UploadResult {
        case success(ShareUploadPayload)
        case failure
    }

    // MARK: Encoding

    private static func encode(_ image: UIImage, qualities: [CGFloat], maxBytes: Int) -> Data? {
        var last: Data?
        for quality in qualities {
            if let data = image.jpegData(compressionQuality: quality) {
                last = data
                if data.count <= maxBytes { return data }
            }
        }
        if let data = last, data.count <= maxBytes { return data }
        return nil
    }

    private static func resized(_ image: UIImage, to size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// A 160 px square crop around the creature, as JPEG.
    private static func thumbnail(_ image: UIImage, centreX: Double, centreY: Double) -> Data? {
        guard let cg = image.cgImage else { return nil }
        let width = CGFloat(cg.width)
        let height = CGFloat(cg.height)
        let side = min(min(width, height), max(240, min(width, height) * 0.35))
        guard side > 0 else { return nil }
        let x = min(max(CGFloat(centreX) - side / 2, 0), width - side)
        let y = min(max(CGFloat(centreY) - side / 2, 0), height - side)
        guard let cropped = cg.cropping(to: CGRect(x: x.rounded(), y: y.rounded(),
                                                   width: side.rounded(), height: side.rounded())) else { return nil }
        let small = resized(UIImage(cgImage: cropped), to: CGSize(width: 160, height: 160))
        return small.jpegData(compressionQuality: 0.8)
    }

    // MARK: Teaser

    /// 1200 x 630: the photo, blurred and darkened, the creature and the title.
    private static func renderTeaser(photo: UIImage, species: Species, title: String, brand: String) -> UIImage {
        let canvas = CGSize(width: 1200, height: 630)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let creature = CreatureArt.image(species: species, side: 360, silhouette: false)
        let blurred = blurredBackdrop(photo)
        return UIGraphicsImageRenderer(size: canvas, format: format).image { context in
            let cg = context.cgContext
            UIColor(red: 20.0 / 255, green: 22.0 / 255, blue: 26.0 / 255, alpha: 1).setFill()
            cg.fill(CGRect(origin: .zero, size: canvas))

            // Photo, aspect-filled.
            let source = blurred.size
            if source.width > 0, source.height > 0 {
                let fill = max(canvas.width / source.width, canvas.height / source.height)
                let drawSize = CGSize(width: source.width * fill, height: source.height * fill)
                blurred.draw(in: CGRect(x: (canvas.width - drawSize.width) / 2,
                                        y: (canvas.height - drawSize.height) / 2,
                                        width: drawSize.width, height: drawSize.height))
            }
            UIColor.black.withAlphaComponent(0.6).setFill()
            cg.fill(CGRect(origin: .zero, size: canvas))

            // Creature on the right.
            creature.draw(in: CGRect(x: 1200 - 360 - 70, y: (630 - 360) / 2, width: 360, height: 360))

            // Title on the left, vertically centred.
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .left
            paragraph.lineBreakMode = .byWordWrapping
            let titleAttributes: [NSAttributedString.Key: Any] = [
                .font: roundedFont(size: 88, weight: .heavy),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            let titleWidth: CGFloat = 640
            let attributed = NSAttributedString(string: title, attributes: titleAttributes)
            let bounds = attributed.boundingRect(with: CGSize(width: titleWidth, height: 400),
                                                 options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                 context: nil)
            let titleHeight = min(ceil(bounds.height), 400)
            attributed.draw(with: CGRect(x: 70, y: (630 - titleHeight) / 2, width: titleWidth, height: titleHeight),
                            options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)

            // Brand, bottom left.
            let brandAttributes: [NSAttributedString.Key: Any] = [
                .font: roundedFont(size: 34, weight: .bold),
                .foregroundColor: UIColor(red: 232.0 / 255, green: 178.0 / 255, blue: 58.0 / 255, alpha: 1),
            ]
            (brand as NSString).draw(at: CGPoint(x: 70, y: 630 - 40 - 44), withAttributes: brandAttributes)
        }
    }

    private static func roundedFont(size: CGFloat, weight: UIFont.Weight) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let descriptor = base.fontDescriptor.withDesign(.rounded) {
            return UIFont(descriptor: descriptor, size: size)
        }
        return base
    }

    /// Down- then up-scales so the photo is a soft backdrop that does not give the spot away.
    private static func blurredBackdrop(_ photo: UIImage) -> UIImage {
        let size = photo.size
        guard size.width > 0, size.height > 0 else { return photo }
        let factor = 48 / max(size.width, size.height)
        let tiny = CGSize(width: max((size.width * factor).rounded(), 1), height: max((size.height * factor).rounded(), 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: tiny, format: format).image { context in
            context.cgContext.interpolationQuality = .high
            photo.draw(in: CGRect(origin: .zero, size: tiny))
        }
    }
}
