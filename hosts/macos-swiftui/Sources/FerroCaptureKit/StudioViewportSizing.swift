import CoreGraphics
import Foundation

/// Computed outer beautifier card size and inner proportional media rect for Studio viewers.
public struct FittedStudioFrame: Sendable, Equatable {
    public let cardSize: CGSize
    public let mediaSize: CGSize

    public init(cardSize: CGSize, mediaSize: CGSize) {
        self.cardSize = cardSize
        self.mediaSize = mediaSize
    }
}

/// Proportional full-viewport sizing helper shared by Image Studio and Video Studio.
public enum StudioViewportSizing {

    /// Fits an image or video card proportionally inside `availableSize`, keeping exact aspect ratio
    /// and using the full viewport budget without hardcoded pixel caps or letterboxing.
    public static func fittedCardSize(
        mediaSize: CGSize,
        availableSize: CGSize,
        padding: CGFloat,
        chromeHeight: CGFloat,
        forcedAspectRatio: Double? = nil
    ) -> FittedStudioFrame {
        let availW = max(120, availableSize.width.isFinite ? availableSize.width : 800)
        let availH = max(120, availableSize.height.isFinite ? availableSize.height : 600)
        let safePad = max(0, padding.isFinite ? padding : 0)
        let safeChrome = max(0, chromeHeight.isFinite ? chromeHeight : 0)

        if let forced = forcedAspectRatio, forced.isFinite, forced > 0 {
            let ratio = CGFloat(forced)
            let cardHByWidth = availW / ratio
            let cardSize: CGSize
            if cardHByWidth <= availH {
                cardSize = CGSize(width: availW, height: cardHByWidth)
            } else {
                cardSize = CGSize(width: availH * ratio, height: availH)
            }
            let innerW = max(1, cardSize.width - safePad * 2)
            let innerH = max(1, cardSize.height - safePad * 2 - safeChrome)
            return FittedStudioFrame(
                cardSize: cardSize,
                mediaSize: CGSize(width: innerW, height: innerH)
            )
        }

        let validMedia = mediaSize.width.isFinite && mediaSize.height.isFinite &&
            mediaSize.width > 0 && mediaSize.height > 0
        let mediaAspect = validMedia ? (mediaSize.width / mediaSize.height) : (16.0 / 10.0)

        let maxInnerW = max(40, availW - safePad * 2)
        let maxInnerH = max(40, availH - safePad * 2 - safeChrome)

        let mediaHByWidth = maxInnerW / mediaAspect
        let fittedMedia: CGSize
        if mediaHByWidth <= maxInnerH {
            fittedMedia = CGSize(width: maxInnerW, height: max(1, mediaHByWidth))
        } else {
            fittedMedia = CGSize(width: max(1, maxInnerH * mediaAspect), height: maxInnerH)
        }
        let cardSize = CGSize(
            width: fittedMedia.width + safePad * 2,
            height: fittedMedia.height + safeChrome + safePad * 2
        )
        return FittedStudioFrame(cardSize: cardSize, mediaSize: fittedMedia)
    }
}
