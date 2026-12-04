import SwiftUI

/// How big a photo or video is drawn in the viewer: fitted to the window until a grip is dragged, never stretched.
struct VaultViewerLayout: Equatable {
    static let openingMargin = CGSize(width: 80, height: 56)
    static let edgeMargin = CGSize(width: 8, height: 8)

    let picture: CGSize
    let area: CGSize
    let smallestWidth: CGFloat

    func size(chosenWidth: CGFloat?) -> CGSize {
        guard let chosenWidth else { return fitted(inside: Self.openingMargin) }
        let largest = fitted(inside: Self.edgeMargin)
        let width = min(max(chosenWidth, smallestWidth), largest.width)
        return CGSize(width: width, height: width * largest.height / largest.width)
    }

    private func fitted(inside margin: CGSize) -> CGSize {
        let room = CGSize(width: max(area.width - 2 * margin.width, 1), height: max(area.height - 2 * margin.height, 1))
        let scale = min(room.width / picture.width, room.height / picture.height)
        return CGSize(width: picture.width * scale, height: picture.height * scale)
    }
}

/// How far into a photo the viewer is zoomed and which part of it shows, measured in the photo's frame so resizing the frame keeps it.
struct VaultPhotoZoom: Equatable {
    static let range: ClosedRange<CGFloat> = 1...10
    static let step: CGFloat = 1.25

    private(set) var scale: CGFloat = 1
    /// How far the photo's center is from the frame's, as a fraction of the frame.
    private(set) var shift = CGSize.zero

    var isZoomed: Bool { scale > 1 }

    /// The spot of the photo under `anchor` stays there.
    func zoomed(to wanted: CGFloat, around anchor: UnitPoint = .center) -> VaultPhotoZoom {
        var next = self
        next.scale = min(max(wanted, Self.range.lowerBound), Self.range.upperBound)
        let growth = next.scale / scale
        let spot = CGSize(width: anchor.x - 0.5, height: anchor.y - 0.5)
        next.shift = CGSize(width: spot.width - (spot.width - shift.width) * growth,
                            height: spot.height - (spot.height - shift.height) * growth)
        return next.keptOverFrame()
    }

    func moved(by distance: CGSize, in frame: CGSize) -> VaultPhotoZoom {
        var next = self
        next.shift = CGSize(width: shift.width + distance.width / frame.width, height: shift.height + distance.height / frame.height)
        return next.keptOverFrame()
    }

    private func keptOverFrame() -> VaultPhotoZoom {
        let most = (scale - 1) / 2
        var next = self
        next.shift = CGSize(width: min(max(shift.width, -most), most), height: min(max(shift.height, -most), most))
        return next
    }
}
