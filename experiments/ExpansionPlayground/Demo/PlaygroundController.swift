import SwiftUI
import UIKit

@MainActor
final class PlaygroundController: UIViewController {
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let mode = UISegmentedControl(items: ["全屏详情", "居中卡片"])
    private let slow = UISwitch()
    private let slot = UIView()
    private let course = UIButton(type: .custom)
    private let cancel = UIButton(configuration: .filled())
    private var engine = ExpansionCoordinator()
    private var detail: UIHostingController<CourseDetail>?
    private var lastBounds = CGRect.zero

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        view.tintColor = .systemIndigo
        scroll.contentInsetAdjustmentBehavior = .never
        view.addSubview(scroll)
        stack.axis = .vertical
        stack.spacing = 20
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let guide = scroll.contentLayoutGuide
        NSLayoutConstraint.activate([
            guide.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            stack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -20),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 520)
        ])
        let width = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -40)
        width.priority = .defaultHigh
        width.isActive = true
        stack.addArrangedSubview(label("EXPANSION  /  01", .caption1, .systemIndigo))
        stack.addArrangedSubview(label("课程卡片转场", .largeTitle))
        mode.selectedSegmentIndex = 0
        stack.addArrangedSubview(mode)
        let row = UIStackView(arrangedSubviews: [label("慢放 · ¼ 倍速", .body), slow])
        row.alignment = .center
        slow.onTintColor = .systemIndigo
        stack.addArrangedSubview(row)
        stack.addArrangedSubview(label("星期二    ·    第 8 周", .headline))
        slot.heightAnchor.constraint(equalToConstant: 136).isActive = true
        stack.addArrangedSubview(slot)
        slot.addSubview(course)
        course.layer.cornerCurve = .continuous
        course.layer.cornerRadius = 8
        course.backgroundColor = .systemIndigo
        course.setTitle("机器学习\n\n明理楼 302\n14:00 – 15:40", for: .normal)
        course.setTitleColor(.white, for: .normal)
        course.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        course.titleLabel?.numberOfLines = 0
        course.accessibilityLabel = "打开机器学习课程详情"
        course.addTarget(self, action: #selector(presentCourse), for: .touchUpInside)
        stack.addArrangedSubview(label("点按课程展开，点右上角关闭。开启慢放后，可在展开或收回途中点「取消转场」，回到操作前的页面。", .subheadline, .secondaryLabel))
        cancel.configuration?.title = "取消转场"
        cancel.configuration?.cornerStyle = .capsule
        cancel.isHidden = true
        cancel.addTarget(self, action: #selector(cancelTransition), for: .touchUpInside)
        view.addSubview(cancel)
    }

    private func label(_ text: String, _ style: UIFont.TextStyle, _ color: UIColor = .label) -> UILabel {
        let result = UILabel()
        result.text = text
        result.textColor = color
        result.font = .preferredFont(forTextStyle: style)
        result.adjustsFontForContentSizeCategory = true
        result.numberOfLines = 0
        return result
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        if lastBounds != view.bounds || scroll.frame != safe { resetPresentation() }
        lastBounds = view.bounds
        scroll.frame = safe
        scroll.layoutIfNeeded()
        if course.superview === slot {
            course.frame = CGRect(x: 0, y: 0, width: min(170, slot.bounds.width), height: slot.bounds.height)
        }
        cancel.frame = CGRect(x: safe.midX - 74, y: safe.maxY - 56, width: 148, height: 44)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        resetPresentation()
    }

    func resetPresentation() { engine.reset() }

    @objc private func cancelTransition() { engine.cancel() }

    @objc private func presentCourse() {
        guard engine.phase == .idle, !scroll.isDecelerating, !scroll.isDragging else { return }
        let full = mode.selectedSegmentIndex == 0
        let safe = view.safeAreaLayoutGuide.layoutFrame.insetBy(dx: 20, dy: 20)
        guard safe.size.width > 0, safe.size.height > 0 else { return }
        let w = min(420, safe.width)
        let h = min(520, safe.height)
        let target = full ? view.bounds : CGRect(x: safe.midX - w / 2, y: safe.midY - h / 2, width: w, height: h)
        engine = ExpansionCoordinator(slowMotion: slow.isOn)
        engine.didChange = { [weak self] phase in self?.update(phase) }
        let host = UIHostingController(rootView: CourseDetail { [weak self] in self?.engine.close() })
        host.view.backgroundColor = .clear
        addChild(host)
        detail = host
        if engine.present(in: view, source: course, destination: host.view, target: target, radius: full ? 0 : 22) {
            host.didMove(toParent: self)
        } else {
            host.removeFromParent()
            detail = nil
        }
    }

    private func update(_ phase: ExpansionCoordinator.Phase) {
        scroll.isScrollEnabled = phase == .idle
        scroll.accessibilityElementsHidden = phase != .idle
        cancel.isHidden = phase != .opening && phase != .closing
        if !cancel.isHidden { view.bringSubviewToFront(cancel) }
        if phase == .idle {
            detail?.willMove(toParent: nil)
            detail?.removeFromParent()
            detail = nil
        }
    }
}
