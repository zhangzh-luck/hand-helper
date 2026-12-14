import UIKit
import UniformTypeIdentifiers

final class ActionViewController: UIViewController {
    private let prompt = UILabel()
    private let saveButton = UIButton(configuration: .filled())
    private var pending: (TimetableBridge, AcademicTimetablePage)?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let title = UILabel()
        title.font = .preferredFont(forTextStyle: .title2)
        title.text = "导入航的助手"
        prompt.numberOfLines = 0
        prompt.text = "正在读取学期课表…"
        saveButton.setTitle("保存到航的助手待预览", for: .normal)
        saveButton.isHidden = true
        saveButton.addTarget(self, action: #selector(save), for: .touchUpInside)
        let cancel = UIButton(configuration: .plain())
        cancel.setTitle("关闭", for: .normal)
        cancel.addTarget(self, action: #selector(finish), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [title, prompt, saveButton, cancel])
        stack.axis = .vertical
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24)
        ])

        let type = UTType.propertyList.identifier
        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        guard let provider = items.flatMap({ $0.attachments ?? [] })
            .first(where: { $0.hasItemConformingToTypeIdentifier(type) }) else {
            prompt.text = "请在 Safari 的学期理论课表页面使用此操作。"
            return
        }
        provider.loadItem(forTypeIdentifier: type, options: nil) { [weak self] item, _ in
            let result = (item as? [String: Any])?[NSExtensionJavaScriptPreprocessingResultsKey] as? [String: String]
            DispatchQueue.main.async { self?.presentResult(result) }
        }
    }

    private func presentResult(_ result: [String: String]?) {
        switch result?["status"] {
        case "week":
            prompt.text = "请先选择全部周次，查询后再分享。"
        case "missing":
            prompt.text = "请在 Safari 中打开云南师大学期理论课表。若课表嵌在其他页面中，请单独打开课表后再分享。"
        case "ok":
            do {
                let page = try TimetableBridge.decode(result?["timetable"] ?? "")
                pending = (try TimetableBridge.read(), page)
                prompt.text = "\(page.term) 学期\n\(Set(page.entries.map(\.name)).count) 门课程，\(page.entries.count) 条排课，\(page.notes.count) 条备注。\n\n保存后请切回航的助手，核对详情并确认导入。"
                saveButton.isHidden = false
            } catch { prompt.text = error.localizedDescription }
        default:
            prompt.text = "没有读取到完整课表。请检查是否已登录并等课表显示后再试。"
        }
    }

    @objc private func save() {
        guard let (draft, page) = pending else { return }
        do {
            try draft.save(page)
            finish()
        } catch { prompt.text = error.localizedDescription }
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
    }
}
