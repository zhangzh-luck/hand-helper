#if DEBUG || NAV_TRANSITION_DIAGNOSTICS
import SwiftUI
import UIKit
import QuartzCore

enum NavigationDiagnosticScenario: String, CaseIterable {
    case a = "A：外层 + 双标题"
    case b = "B：外层 + UIKit 标题"
    case c = "C：内层 + 双标题"
}

/// Diagnostic builds only. Records public bar and layer geometry, never private subviews.
@MainActor
final class NavigationTransitionDiagnostics: NSObject, ObservableObject {
    static let shared = NavigationTransitionDiagnostics()
    private static let buildMarker = "HANDHELPER_NAV_DIAGNOSTICS_ABC_COPY_CLEAR_V1"
    @Published var scenario: NavigationDiagnosticScenario = .a
    private weak var navigation: UINavigationController?
    private weak var destination: UIViewController?
    private var link: CADisplayLink?
    private var remainingFrames: Int?
    private var startedAt: CFTimeInterval = 0
    private var lines: [String] = []
    private let maximumLines = 1800

    func start(navigation: UINavigationController, destination: UIViewController) {
        link?.invalidate()
        self.navigation = navigation
        self.destination = destination
        remainingFrames = nil
        startedAt = CACurrentMediaTime()
        append("\n=== \(Self.buildMarker) \(scenario.rawValue) iOS=\(UIDevice.current.systemVersion) device=\(UIDevice.current.userInterfaceIdiom.rawValue) ===")
        capture("push-before")
        let timer = CADisplayLink(target: self, selector: #selector(frame(_:)))
        timer.add(to: .main, forMode: .common)
        link = timer
    }

    func event(_ stage: String, navigation: UINavigationController, shown: UIViewController) {
        guard self.navigation === navigation, let destination else { return }
        // Ignore later unrelated destinations; retain pop diagnostics only while sampling.
        guard link != nil, shown === destination || shown === navigation.viewControllers.first else { return }
        capture(stage)
        if stage == "didShow" { remainingFrames = 12 }
    }

    func capture(_ stage: String, cancelled: Bool? = nil) {
        guard let navigation, let destination else { return }
        let bar = navigation.navigationBar
        let model = bar.layer
        let presentation = model.presentation()
        let windowRect = bar.window.map { bar.convert(bar.bounds, to: $0) }
        let presentedWindowRect: CGRect? = {
            guard let presentation, let windowLayer = bar.window?.layer.presentation() else { return nil }
            return presentation.convert(presentation.bounds, to: windowLayer)
        }()
        let layers = presentation.map { "frame=\(NSStringFromCGRect($0.frame)) bounds=\(NSStringFromCGRect($0.bounds)) transform=\(NSStringFromCGAffineTransform($0.affineTransform()))" } ?? "unavailable"
        let stack = navigation.viewControllers.map { $0 === destination ? "about" : ($0 === navigation.viewControllers.first ? "root" : "other") }.joined(separator: ",")
        let target = destination.navigationItem
        append(String(format: "t=%.6f", CACurrentMediaTime()) + " stage=\(stage) cancelled=\(cancelled.map { String(describing: $0) } ?? "n/a") hidden=\(navigation.isNavigationBarHidden) stack=[\(stack)] title=\(target.title ?? "nil") barTopTitle=\(bar.topItem?.title ?? "nil") large=\(target.largeTitleDisplayMode.rawValue) bar.frame=\(NSStringFromCGRect(bar.frame)) bar.bounds=\(NSStringFromCGRect(bar.bounds)) bar.transform=\(NSStringFromCGAffineTransform(bar.transform)) bar.window=\(windowRect.map { NSStringFromCGRect($0) } ?? "nil") margins=\(NSStringFromUIEdgeInsets(bar.layoutMargins)) safe=\(NSStringFromUIEdgeInsets(bar.safeAreaInsets)) model.position=\(NSStringFromCGPoint(model.position)) presentation.window=\(presentedWindowRect.map { NSStringFromCGRect($0) } ?? "unavailable") presentation={\(layers)}")
    }

    func completion(_ stage: String, navigation: UINavigationController, cancelled: Bool) {
        guard self.navigation === navigation, link != nil else { return }
        capture(stage, cancelled: cancelled)
    }

    @objc private func frame(_ displayLink: CADisplayLink) {
        guard navigation != nil, destination != nil else { stop(); return }
        guard CACurrentMediaTime() - startedAt < 8 else { capture("sampling-timeout"); stop(); return }
        capture(remainingFrames == nil ? "frame-transition" : "frame-after")
        if let remainingFrames {
            self.remainingFrames = remainingFrames - 1
            if remainingFrames <= 1 { stop() }
        }
    }

    func copy() { UIPasteboard.general.string = lines.joined(separator: "\n") }
    func clear() { lines.removeAll() }
    private func stop() { link?.invalidate(); link = nil; remainingFrames = nil }
    private func append(_ line: String) {
        lines.append(line)
        if lines.count > maximumLines { lines.removeFirst(lines.count - maximumLines) }
    }
}
#endif
