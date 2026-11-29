import SwiftUI
import UIKit

/// panel.css v0.3.12 `.tabbar .tab-badge`: the count sits off the icon's top-right
/// corner, not over it. The system tab badge covers the icon, so the Closet tab
/// draws its own: the symbol in the tab's colour, the badge beside its corner,
/// padded evenly so the symbol stays where the other tabs' are.
enum BadgedTabIcon {
    static let pointSize: CGFloat = 23

    @MainActor
    static func image(symbol: String, count: Int, selected: Bool, scheme: ColorScheme) -> UIImage? {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let glyph = UIImage(systemName: symbol, withConfiguration: config) else { return nil }
        let tint = (selected ? UIColor(Hub.accent) : UIColor.label).resolvedColor(with: traits)
        guard count > 0 else { return glyph.withTintColor(tint, renderingMode: .alwaysOriginal) }

        let text = count > 99 ? "99+" : "\(count)"
        let font = UIFont.systemFont(ofSize: 11, weight: .bold)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        let badge = CGSize(width: max(18, ceil(textSize.width) + 10), height: 18)
        // Off the corner: starts 6 pt inside the right edge, 7 pt above the top.
        let side = badge.width - 6
        let top: CGFloat = 7
        let size = CGSize(width: glyph.size.width + side * 2, height: glyph.size.height + top * 2)
        let format = UIGraphicsImageRendererFormat(for: traits)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            glyph.withTintColor(tint, renderingMode: .alwaysOriginal)
                .draw(at: CGPoint(x: side, y: top))
            let rect = CGRect(x: side + glyph.size.width - 6, y: 0, width: badge.width, height: badge.height)
            let ring = UIBezierPath(roundedRect: rect.insetBy(dx: -2, dy: -2), cornerRadius: badge.height / 2 + 2)
            UIColor(Hub.card).resolvedColor(with: traits).setFill()
            ring.fill()
            UIColor(Hub.accent).resolvedColor(with: traits).setFill()
            UIBezierPath(roundedRect: rect, cornerRadius: badge.height / 2).fill()
            let origin = CGPoint(x: rect.midX - textSize.width / 2, y: rect.midY - textSize.height / 2)
            (text as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: UIColor.white])
        }
        return image.withRenderingMode(.alwaysOriginal)
    }
}
