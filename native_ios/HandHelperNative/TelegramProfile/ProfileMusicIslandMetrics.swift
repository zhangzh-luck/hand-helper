import Foundation
import CoreGraphics

/// The music island's numbers (slice 8b, F §2.7, `Music.swift:506-549`).
public enum ProfileMusicIslandMetrics {
    public static let height: CGFloat = 24.0
    /// Its top below the status's centre.
    public static let belowStatus: CGFloat = 27.0
    /// How far it pushes the buttons and the cards down.
    public static let push: CGFloat = 40.0
    /// Side insets (the design's 24 looked empty, `Music.swift:521-523`).
    public static let inset: CGFloat = 14.0
    /// The bars' frame and the gap after it.
    public static let barsWidth: CGFloat = 8.0
    public static let barsGap: CGFloat = 8.0
    public static let fontSize: CGFloat = 12.0
}
