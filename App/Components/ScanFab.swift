import SwiftUI
import UIKit

/// The one Scan button: a raised circle at the bottom centre of every screen
/// and sheet, always at the same spot. The tab bar's centre slot sits under it;
/// sheets overlay their own copy at the same position. It's absent only where
/// the system takes over the screen (camera viewfinder, photo picker) because
/// those are presented above our views.
enum ScanFabMetrics {
    static let diameter: CGFloat = 64
    /// Offset from the bottom safe area (negative: dips into the home-indicator
    /// margin so it covers the tab bar's centre item, title included).
    static let bottomGap: CGFloat = -10
    /// Space sheets reserve at the bottom so content isn't hidden behind it.
    static let reserved: CGFloat = diameter + bottomGap + 12
}

struct ScanFab: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let scanning = model.scanner.isScanning
        Button { model.scanner.start() } label: {
            Image(systemName: "wave.3.right")
                .font(.title2.weight(.bold))
                .symbolEffect(.variableColor.iterative, isActive: scanning)
                .foregroundStyle(.white)
                .frame(width: ScanFabMetrics.diameter, height: ScanFabMetrics.diameter)
                .background(Hub.accent, in: Circle())
                .overlay(Circle().strokeBorder(Hub.card, lineWidth: 4))
                .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .opacity(model.permissions.canPhoneTap ? 1 : 0.45)
        .accessibilityLabel(scanning ? "Scanning" : "Scan a tag")
        .accessibilityHint(model.permissions.canPhoneTap ? "Reads a garment tag with your iPhone" : "Phone taps are turned off in Laundry Hub")
        .accessibilityIdentifier("scan")
        .accessibilitySortPriority(-1)
    }
}

/// Places the Scan button at one absolute spot on screen: bottom centre,
/// `bottomGap` from the window's bottom safe area. Each container (the tab view,
/// a sheet, a full-screen flow) measures where it sits on screen and positions
/// its copy there, so the frame is identical even in iOS 26's floating sheets,
/// whose own safe areas differ from the window's.
struct ScanFabOverlay: ViewModifier {
    var reserveSpace: Bool
    /// Fill the reserved space with the screen's surface, so nothing scrolls
    /// under the button: for long forms whose chips would otherwise sit
    /// beneath it mid-scroll (the purchase review).
    var band: Bool = false

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if band {
                    Color.clear.frame(height: ScanFabMetrics.reserved)
                        .background(Hub.surface.ignoresSafeArea(edges: .bottom))
                        .overlay(alignment: .top) { Divider() }
                        .contentShape(Rectangle())
                        .accessibilityHidden(true)
                } else if reserveSpace {
                    Color.clear.frame(height: ScanFabMetrics.reserved).allowsHitTesting(false)
                }
            }
            .overlay {
                GeometryReader { proxy in
                    let container = proxy.frame(in: .global)
                    let target = ScanFabMetrics.screenCenter
                    ScanFab()
                        .position(x: target.x - container.minX, y: target.y - container.minY)
                }
                .ignoresSafeArea()
            }
    }
}

extension ScanFabMetrics {
    /// The button's centre in screen coordinates, from the key window.
    @MainActor static var screenCenter: CGPoint {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow } ?? UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.windows.first }.first
        let bounds = window?.bounds ?? CGRect(x: 0, y: 0, width: 393, height: 852)
        let bottomInset = window?.safeAreaInsets.bottom ?? 34
        return CGPoint(x: bounds.midX, y: bounds.maxY - bottomInset - bottomGap - diameter / 2)
    }
}

extension View {
    /// Use on the root of every sheet and full-screen flow (not on the camera).
    func scanButton(reserveSpace: Bool = true, band: Bool = false) -> some View {
        modifier(ScanFabOverlay(reserveSpace: reserveSpace, band: band))
    }
}
