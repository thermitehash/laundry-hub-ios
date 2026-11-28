import SwiftUI
import UIKit

/// A garment's cover (or a given photo) from the thumbnail cache, falling
/// back to initials on the wash-bin colour like the panel.
struct GarmentPhoto: View {
    @Environment(AppModel.self) private var model
    let garment: Garment
    var photo: PhotoURL?
    var full = false
    @State private var image: UIImage?

    private var target: PhotoURL? { photo ?? garment.photoURLs?.first }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                InitialsTile(name: garment.name, color: model.store.zone(garment.washBin)?.color ?? [154, 165, 168])
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: target?.name) { await load() }
    }

    private func load() async {
        guard let target, let cache = model.photos else { image = nil; return }
        let id = garment.id
        let data = full ? await cache.full(garmentID: id, photo: target) : await cache.thumbnail(garmentID: id, photo: target)
        if let data, let loaded = UIImage(data: data) { image = loaded }
    }
}

/// A purchase card's photo (cards use the same signed photo URLs).
struct CardPhoto: View {
    @Environment(AppModel.self) private var model
    let card: PurchaseCard
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Hub.accentTint
                Image(systemName: "bag").font(.title2).foregroundStyle(Hub.accent)
            }
        }
        .clipped()
        .accessibilityHidden(true)
        .task(id: card.id) {
            guard let photo = card.photoURLs?.first, let cache = model.photos,
                  let data = await cache.thumbnail(garmentID: card.garmentID ?? "", photo: photo) else { return }
            image = UIImage(data: data)
        }
    }
}
