#if SCROLL_EDGE_PROTOTYPE
import SwiftUI
import UIKit

// A separate UIKit tab host reproduces the production host boundary without AppState,
// network access, or account data.
struct ScrollEdgePrototypeHost: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UITabBarController {
        let tabs = UITabBarController()
        let host = UIHostingController(rootView: ScrollEdgeExperimentRoot())
        host.tabBarItem = UITabBarItem(title: "成绩", image: UIImage(systemName: "chart.bar"), tag: 0)
        tabs.viewControllers = [host]
        return tabs
    }
    func updateUIViewController(_ controller: UITabBarController, context: Context) {}
}

private enum Experiment: String, CaseIterable, Identifiable {
    case a = "A · 当前详情结构", b = "B · 系统导航基准", c = "C · safeAreaBar", d = "D · UIKit 控件关联"
    var id: String { rawValue }
}

private struct ScrollEdgeExperimentRoot: View {
    var body: some View {
        NavigationStack {
            List(Experiment.allCases) { item in
                NavigationLink(item.rawValue, value: item)
            }
            .navigationTitle("滚动边缘实验")
            .navigationDestination(for: Experiment.self) { item in
                if #available(iOS 26.0, *) {
                    ExperimentPage(experiment: item)
                } else {
                    ContentUnavailableView("需要 iOS 26", systemImage: "iphone")
                }
            }
        }
    }
}

@available(iOS 26.0, *)
private struct ExperimentPage: View {
    let experiment: Experiment
    @Environment(\.dismiss) private var dismiss
    @State private var resetID = UUID()
    @State private var style = EdgeStyle.soft

    var body: some View {
        Group {
            switch experiment {
            case .a, .b:
                sampleScroll
                    .background(Color(uiColor: .systemGroupedBackground))
                    .navigationTitle("成绩详情")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { resetButton } }
            case .c:
                sampleScroll
                    .safeAreaBar(edge: .top, spacing: 0) { customBar }
                    .toolbar(.hidden, for: .navigationBar)
            case .d:
                UIKitEdgeExperiment(resetID: resetID, style: style, dismiss: { dismiss() }, reset: reset,
                                    selectStyle: { style = $0 })
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
    }

    private var sampleScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    Color.clear.frame(height: 0).id("top")
                    Text("成绩详情").font(.largeTitle.bold())
                    Text(experiment == .b ? "与 A 相同：未发现有依据的安全区改动" : experiment.rawValue)
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(0..<24) { index in
                        VStack(alignment: .leading, spacing: 8) {
                            Text("模拟课程 \(index + 1)").font(.headline)
                            Text("课程成绩 91.68　学分 3.0　绩点 4.0")
                            Text("教学安排与成绩信息仅为模拟数据。")
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(.background, in: RoundedRectangle(cornerRadius: 16))
                    }
                }
                .frame(maxWidth: 1060)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
            }
            .scrollEdgeEffectStyle(style.swiftUI, for: .top)
            .onChange(of: resetID) { _, _ in proxy.scrollTo("top", anchor: .top) }
        }
    }

    private var resetButton: some View {
        Menu {
            Button("回到顶部", action: reset)
            Picker("边缘样式", selection: $style) {
                ForEach(EdgeStyle.allCases) { item in Text(item.rawValue).tag(item) }
            }
        } label: { Image(systemName: "ellipsis") }
    }

    private var customBar: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.glass)
            Spacer()
            Text("成绩详情").font(.headline)
            Spacer()
            resetButton.buttonStyle(.glass)
        }
        .padding(.horizontal, 16).frame(height: 44)
    }

    private func reset() { resetID = UUID() }
}

private enum EdgeStyle: String, CaseIterable, Identifiable {
    case soft = "Soft", automatic = "Automatic", hard = "Hard"
    var id: String { rawValue }
    @available(iOS 26.0, *) var swiftUI: ScrollEdgeEffectStyle {
        switch self { case .soft: .soft; case .automatic: .automatic; case .hard: .hard }
    }
    @available(iOS 26.0, *) var uiKit: UIScrollEdgeEffect.Style {
        switch self { case .soft: .soft; case .automatic: .automatic; case .hard: .hard }
    }
}

@available(iOS 26.0, *)
private struct UIKitEdgeExperiment: UIViewControllerRepresentable {
    let resetID: UUID
    let style: EdgeStyle
    let dismiss: () -> Void
    let reset: () -> Void
    let selectStyle: (EdgeStyle) -> Void
    func makeUIViewController(context: Context) -> UIKitEdgeController {
        UIKitEdgeController(dismiss: dismiss, reset: reset, selectStyle: selectStyle)
    }
    func updateUIViewController(_ controller: UIKitEdgeController, context: Context) {
        controller.apply(resetID: resetID, style: style)
    }
}

@available(iOS 26.0, *)
private final class UIKitEdgeController: UIViewController {
    private let scroll = UIScrollView()
    private let controls = UIView()
    private let onDismiss: () -> Void
    private let onReset: () -> Void
    private let onSelectStyle: (EdgeStyle) -> Void
    private var lastReset: UUID?

    init(dismiss: @escaping () -> Void, reset: @escaping () -> Void, selectStyle: @escaping (EdgeStyle) -> Void) {
        onDismiss = dismiss; onReset = reset; onSelectStyle = selectStyle
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is unsupported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        scroll.translatesAutoresizingMaskIntoConstraints = false
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll); view.addSubview(controls)
        let stack = UIStackView()
        stack.axis = .vertical; stack.spacing = 16
        stack.isLayoutMarginsRelativeArrangement = true
        stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 32, trailing: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        for index in 0..<24 {
            let label = UILabel()
            label.numberOfLines = 0
            label.font = .preferredFont(forTextStyle: .body)
            label.adjustsFontForContentSizeCategory = true
            label.text = "模拟课程 \(index + 1)\n课程成绩 91.68　学分 3.0　绩点 4.0\n教学安排与成绩信息仅为模拟数据。"
            let card = UIView(); card.backgroundColor = .secondarySystemGroupedBackground
            card.layer.cornerRadius = 16
            label.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(label)
            NSLayoutConstraint.activate([label.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
                label.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
                label.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
                label.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18)])
            stack.addArrangedSubview(card)
        }
        let back = UIButton(type: .system); back.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        back.addAction(UIAction { [weak self] _ in self?.onDismiss() }, for: .touchUpInside)
        let reset = UIButton(type: .system); reset.setImage(UIImage(systemName: "arrow.up.to.line"), for: .normal)
        let resetAction = UIAction(title: "回到顶部") { [weak self] _ in self?.onReset() }
        let styles = EdgeStyle.allCases.map { style in
            UIAction(title: style.rawValue) { [weak self] _ in self?.onSelectStyle(style) }
        }
        reset.menu = UIMenu(children: [resetAction, UIMenu(title: "边缘样式", children: styles)])
        reset.showsMenuAsPrimaryAction = true
        let title = UILabel(); title.text = "成绩详情"; title.font = .preferredFont(forTextStyle: .headline)
        for item in [back, title, reset] { item.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(item) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor), stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor), stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            controls.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor), controls.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            controls.trailingAnchor.constraint(equalTo: view.trailingAnchor), controls.heightAnchor.constraint(equalToConstant: 44),
            back.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: 16), back.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            title.centerXAnchor.constraint(equalTo: controls.centerXAnchor), title.centerYAnchor.constraint(equalTo: controls.centerYAnchor),
            reset.trailingAnchor.constraint(equalTo: controls.trailingAnchor, constant: -16), reset.centerYAnchor.constraint(equalTo: controls.centerYAnchor)])
        scroll.contentInset.top = 44
        let interaction = UIScrollEdgeElementContainerInteraction()
        interaction.scrollView = scroll; interaction.edge = .top
        controls.addInteraction(interaction)
    }
    func apply(resetID: UUID, style: EdgeStyle) {
        loadViewIfNeeded()
        scroll.topEdgeEffect.style = style.uiKit
        if let lastReset, lastReset != resetID {
            scroll.setContentOffset(CGPoint(x: 0, y: -scroll.adjustedContentInset.top), animated: false)
        }
        lastReset = resetID
    }
}
#endif
