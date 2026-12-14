import SwiftUI
import WebKit

enum PortalLoadFailure {
    static func describe(_ error: NSError, fallback: URL?, committed: Bool) -> String? {
        let reason: String
        if error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorCancelled: return nil
            case NSURLErrorTimedOut: reason = "连接超时。请切换网络后重试。"
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: reason = "无法解析学校网站域名，请检查网络或 DNS。"
            case NSURLErrorCannotConnectToHost: reason = "无法连接学校服务器，请换用其他网络重试。"
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: reason = "网络连接已断开。"
            case NSURLErrorHTTPTooManyRedirects: reason = "登录跳转次数过多，请关闭导入后重新登录。"
            case NSURLErrorAppTransportSecurityRequiresSecureConnection: reason = "系统阻止了不安全的网页连接。"
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
                 NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
                 NSURLErrorServerCertificateHasUnknownRoot: reason = "无法验证安全连接，请检查系统日期或联系学校。"
            default: reason = "网络请求失败。"
            }
        } else {
            reason = "浏览器无法加载此页面。"
        }
        // SSO URLs and localized errors can contain tickets. Show only the host and code.
        let failed = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL
            ?? (error.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap { URL(string: $0) }
        let host = failed?.host ?? fallback?.host ?? "未知站点"
        let stage = committed ? "加载中断" : "打开失败"
        return "\(host) · \(stage)（\(error.code)）\n\(reason)\n也可返回使用 Excel 导入。"
    }
}

struct AcademicTimetableEntry: Codable, Identifiable {
    var id: Int { index }
    let index: Int
    let weekday: Int
    let name: String
    let teacher: String?
    let classroom: String?
    let classLabel: String?
    let weeks: [Int]
    let startPeriod: Int
    let endPeriod: Int
}

struct AcademicTimetablePage: Codable {
    let term: String
    let week: String
    let entries: [AcademicTimetableEntry]
    let notes: [String]
}

/// One disposable data store is shared by the portal and every SSO popup in this presentation.
@MainActor
final class AcademicPortalSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var current: WKWebView
    @Published private(set) var loading = false
    @Published private(set) var canGoBack = false
    @Published private(set) var isTimetable = false
    @Published private(set) var hasTeachingSession = false
    @Published var message: String?
    @Published private(set) var preview: AcademicTimetablePage?
    private let store: WKWebsiteDataStore
    fileprivate private(set) var windows: [WKWebView] = []
    private var pageProbe: Task<Void, Never>?
    @Published private(set) var pageCommitted = false
    private var invalidated = false
    private var generation = 0
    private static let portal = URL(string: "https://portal.ynnu.edu.cn/")!

    override init() {
        let store = WKWebsiteDataStore.nonPersistent()
        self.store = store
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        current = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        attach(current)
        openPortal()
    }

    private func attach(_ webView: WKWebView) {
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        windows.append(webView)
    }

    func back() {
        if current.canGoBack { current.goBack() }
        else if windows.count > 1 { closeCurrentWindow() }
    }

    func openPortal() {
        guard !invalidated else { return }
        while windows.count > 1 { detachLastWindow() }
        current = windows[0]
        current.stopLoading()
        updateState()
        loading = true
        current.load(URLRequest(url: Self.portal, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func reload() {
        guard !invalidated else { return }
        if current.backForwardList.currentItem == nil || current.url?.absoluteString == "about:blank" {
            if windows.count > 1 { closeCurrentWindow() } else { openPortal() }
        } else {
            current.reload()
        }
    }

    func readTimetable() {
        guard !invalidated, isTimetable, let url = current.url,
              url.scheme?.lowercased() == "https", url.host?.lowercased() == "jwmis.ynnu.edu.cn",
              url.port == nil || url.port == 443, url.path == "/jsxsd/xskb/xskb_list.do" else { return }
        preview = nil
        let source = """
        if (location.protocol !== 'https:' || location.hostname !== 'jwmis.ynnu.edu.cn' ||
            (location.port && location.port !== '443') || location.pathname !== '/jsxsd/xskb/xskb_list.do') {
            throw new Error('页面已变化');
        }
        const table = document.querySelector('table#kbtable');
        const term = document.querySelector('[name=xnxq01id]');
        const week = document.querySelector('[name=zc]');
        if (!table || !term || !week) throw new Error('页面不是完整的学期课表');
        if (week.value !== '') throw new Error('请先在网页中选择全部周次');
        // Adapted from ShiGuangSchedule/shiguang_warehouse JSNU_01.js (MIT).
        // https://github.com/ShiGuangSchedule/shiguang_warehouse/tree/6884987abf95976268c393d1750d175155883351
        function parseWeeks(value) {
            const odd = /单/.test(value), even = /双/.test(value);
            if (odd && even) throw new Error('周次单双周冲突');
            const expression = value.replace(/[（(]周[）)]/g, '').replace(/[（(]?[单双]周?[）)]?/g, '')
                .replace(/[周第\\s]/g, '').replace(/[，、]/g, ',').replace(/[—–－]/g, '-');
            const result = new Set();
            for (const part of expression.split(',')) {
                if (!part) continue;
                const match = part.match(/^(\\d+)(?:-(\\d+))?$/);
                if (!match) throw new Error('无法识别周次');
                const start = Number(match[1]), end = Number(match[2] || match[1]);
                if (start < 1 || end < start || end > 60) throw new Error('周次超出范围');
                for (let i = start; i <= end; i++) if ((!odd || i % 2) && (!even || !(i % 2))) result.add(i);
            }
            return [...result].sort((a, b) => a - b);
        }
        const entries = [], seen = new Set();
        let notes = [];
        for (const row of table.rows) {
            const cells = Array.from(row.cells);
            if (cells.length === 2 && cells[0].textContent.includes('备注')) {
                const rawNotes = cells[1].textContent.split(/[;；]/).map(x => x.trim()).filter(Boolean);
                notes = rawNotes.filter(note => {
                    const short = note.match(/^(.+?)\\s*\\(([\\d,，-]+)\\)$/);
                    if (!short) return true;
                    const name = short[1].replace(/\\s/g, '');
                    return !rawNotes.some(other => other !== note &&
                        other.replace(/\\s/g, '').startsWith(name) &&
                        other.includes(short[2] + '周'));
                });
                continue;
            }
            if (cells.length !== 8 || cells[0].tagName !== 'TH') continue;
            for (let day = 1; day <= 7; day++) {
                for (const node of cells[day].querySelectorAll('.kbcontent')) {
                    for (const block of node.innerHTML.split(/-{10,}\\s*<br\\s*\\/?>/i)) {
                        const section = document.createElement('div');
                        section.innerHTML = block;
                        section.querySelectorAll('.item-box').forEach(item => item.remove());
                        const first = Array.from(section.childNodes).find(n => n.nodeType === 3 && n.textContent.trim());
                        const name = first?.textContent.trim();
                        const time = section.querySelector('font[title="周次(节次)"]')?.textContent.trim();
                        if (!name && !time) continue;
                        if (!name || !time) throw new Error('课程信息不完整');
                        const period = time.match(/\\[(\\d+)\\s*[-至]\\s*(\\d+)节\\]/);
                        if (!period) throw new Error('课程缺少实际节次');
                        const weeks = parseWeeks(time.slice(0, time.indexOf('[')));
                        if (!weeks.length) throw new Error('课程缺少周次');
                        const teacher = section.querySelector('font[title="老师"],font[title="教师"]')?.textContent.trim() || null;
                        const classroom = section.querySelector('font[title="教室"]')?.textContent.trim() || null;
                        const classLabel = Array.from(section.childNodes)
                            .filter(n => n.nodeType === 3).map(n => n.textContent.trim())
                            .find(x => /^[（(][^（）()]+[）)]$/.test(x)) || null;
                        const startPeriod = Number(period[1]), endPeriod = Number(period[2]);
                        const key = JSON.stringify([day, startPeriod, endPeriod, name, weeks, teacher, classroom, classLabel]);
                        if (seen.has(key)) continue;
                        seen.add(key);
                        entries.push({index: entries.length, weekday: day, name, teacher, classroom, classLabel, weeks, startPeriod, endPeriod});
                    }
                }
            }
        }
        if (!entries.length && !notes.length) throw new Error('课表为空或页面结构已变化');
        return JSON.stringify({term: term.value, week: week.value, entries, notes});
        """
        let webView = current
        let revision = generation
        webView.callAsyncJavaScript(source, arguments: [:], in: nil, in: .page) { [weak self, weak webView] result in
            Task { @MainActor in
                guard let self, let webView, !self.invalidated, self.generation == revision,
                      webView === self.current, webView.url == url else { return }
                switch result {
                case let .success(value):
                    guard let json = value as? String, let data = json.data(using: .utf8),
                          let parsed = try? JSONDecoder().decode(AcademicTimetablePage.self, from: data) else {
                        self.message = "课表页面无法解析，请检查登录状态或改用 Excel 导入。"
                        return
                    }
                    self.preview = parsed
                case .failure:
                    self.message = "请确认已登录教务系统，并在课表页面选择全部周次。"
                }
            }
        }
    }

    func openTimetable() {
        guard !invalidated, hasTeachingSession else { return }
        current.load(URLRequest(url: URL(string: "https://jwmis.ynnu.edu.cn/jsxsd/xskb/xskb_list.do")!))
    }

    func close() {
        invalidated = true
        pageProbe?.cancel()
        for webView in windows {
            webView.stopLoading()
            webView.navigationDelegate = nil
            webView.uiDelegate = nil
            webView.removeFromSuperview()
        }
        windows.removeAll()
        preview = nil
    }

    private func closeCurrentWindow() {
        guard windows.count > 1 else { return }
        detachLastWindow()
        current = windows[windows.count - 1]
        updateState()
        if !current.isLoading { inspectPage(current) }
        else if current.backForwardList.currentItem?.url == current.url { probePage(current) }
    }

    private func detachLastWindow() {
        let closing = windows.removeLast()
        closing.stopLoading()
        closing.navigationDelegate = nil
        closing.uiDelegate = nil
        closing.removeFromSuperview()
    }

    private func updateState() {
        pageProbe?.cancel()
        pageCommitted = false
        generation += 1
        hasTeachingSession = false
        canGoBack = current.canGoBack || windows.count > 1
        loading = current.isLoading
        isTimetable = false
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !invalidated, navigationAction.targetFrame == nil else { return nil }
        configuration.websiteDataStore = store
        let child = WKWebView(frame: .zero, configuration: configuration)
        attach(child)
        current = child
        updateState()
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        if webView === current { closeCurrentWindow() }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        guard webView === current else { return }
        updateState()
        loading = true
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard webView === current, !invalidated else { return }
        pageCommitted = true
        canGoBack = webView.canGoBack || windows.count > 1
        probePage(webView)
    }

    // A slow frame can delay didFinish even after the authenticated menu is usable.
    private func probePage(_ webView: WKWebView) {
        guard let url = webView.url, url.scheme == "https", url.host == "jwmis.ynnu.edu.cn",
              url.port == nil || url.port == 443 else { return }
        let revision = generation
        pageProbe?.cancel()
        pageProbe = Task { @MainActor [weak self, weak webView] in
            for delay in [250, 500, 1000, 2000, 4000, 8000, 15000] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, let webView, !self.invalidated, self.generation == revision,
                      self.current === webView, webView.url == url, !self.hasTeachingSession else { return }
                self.inspectPage(webView)
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === current, !invalidated else { return }
        updateState()
        loading = false
        inspectPage(webView)
    }

    private func inspectPage(_ webView: WKWebView) {
        let revision = generation
        guard let url = webView.url, url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "jwmis.ynnu.edu.cn",
              url.port == nil || url.port == 443 else { return }
        if url.path != "/jsxsd/xskb/xskb_list.do" {
            let menu = """
            if (location.origin !== 'https://jwmis.ynnu.edu.cn' || document.querySelector('input[type=password]')) return false;
            const path = '/jsxsd/xskb/xskb_list.do';
            const linked = Array.from(document.querySelectorAll('a[href]')).some(a => {
                try { const u = new URL(a.href, location.href); return u.origin === location.origin && u.pathname === path; }
                catch (_) { return false; }
            });
            const studentMenu = document.querySelector('li[data-sjcode="NEW_XSD_PYGL_WDKB_XQLLKB"][data-url="/xskb/xskb_list.do"]');
            return linked || !!(studentMenu && document.querySelector('iframe#Frame0'));
            """
            webView.callAsyncJavaScript(menu, arguments: [:], in: nil, in: .defaultClient) { [weak self, weak webView] result in
                Task { @MainActor in
                    guard let self, let webView, !self.invalidated, webView === self.current,
                          self.generation == revision, webView.url == url, case let .success(value) = result else { return }
                    if (value as? Bool) == true { self.hasTeachingSession = true }
                }
            }
            return
        }
        // A successful HTTP response alone is insufficient: login/error pages can use the same URL.
        webView.callAsyncJavaScript("return !!document.querySelector('table#kbtable') && !!document.querySelector('[name=xnxq01id]');", arguments: [:], in: nil, in: .page) { [weak self, weak webView] result in
            Task { @MainActor in
                guard let self, let webView, !self.invalidated, webView === self.current,
                      self.generation == revision, webView.url == url, case let .success(value) = result else { return }
                self.isTimetable = (value as? Bool) == true
                self.hasTeachingSession = self.isTimetable
            }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        reportFailure(webView, error: error, committed: false)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        reportFailure(webView, error: error, committed: true)
    }

    private func reportFailure(_ webView: WKWebView, error: Error, committed: Bool) {
        guard webView === current, !invalidated else { return }
        guard let detail = PortalLoadFailure.describe(error as NSError, fallback: webView.url, committed: committed) else {
            if !webView.isLoading { loading = false }
            return
        }
        updateState()
        loading = false
        message = detail
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        guard webView === current, !invalidated else { return }
        updateState()
        loading = false
        message = "网页进程已停止，请重新打开统一门户。"
    }
}

private struct AcademicPortalWebView: UIViewRepresentable {
    @ObservedObject var session: AcademicPortalSession
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ container: UIView, context: Context) {
        // Keep the opener mounted while the SSO popup uses window.opener.
        for webView in session.windows {
            if webView.superview !== container {
                webView.frame = container.bounds
                webView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                container.addSubview(webView)
            }
            webView.isUserInteractionEnabled = webView === session.current
            webView.accessibilityElementsHidden = webView !== session.current
        }
        if session.current.superview === container { container.bringSubviewToFront(session.current) }
    }
}

struct AcademicPortalView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss
    @StateObject private var session = AcademicPortalSession()
    @State private var showingPreview = false
    @State private var startDate = Date()
    @State private var knownStartDate = false
    @State private var termsLoaded = false
    @State private var confirmingImport = false
    @State private var importing = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if session.loading && !session.hasTeachingSession {
                    let stage = session.pageCommitted ? "正在加载网页内容" : "等待服务器响应"
                    ProgressView(stage + " · " + (session.current.url?.host ?? "统一门户")).font(.footnote)
                }
                AcademicPortalWebView(session: session)
                if session.isTimetable {
                    Button("读取课表预览") { session.readTimetable() }.padding()
                } else if session.hasTeachingSession {
                    Button("打开学期课表") { session.openTimetable() }.padding()
                } else {
                    Text("请先手动登录统一门户并进入教务系统，然后打开学期课表。")
                        .font(.footnote).padding()
                }
            }
            .navigationTitle("教务系统")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { session.close(); dismiss() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { session.back() } label: { Image(systemName: "chevron.left") }
                        .disabled(!session.canGoBack).accessibilityLabel("返回")
                    Button { session.reload() } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("刷新")
                    Button("课表") { session.openTimetable() }.disabled(!session.hasTeachingSession)
                }
            }
            .alert("教务系统", isPresented: Binding(get: { session.message != nil }, set: { if !$0 { session.message = nil } })) {
                if session.canGoBack { Button("返回上一页") { session.back() } }
                Button("重新打开统一门户") { session.openPortal() }
                Button("确定", role: .cancel) { session.message = nil }
            } message: { Text(session.message ?? "") }
            .onChange(of: session.preview != nil) { _, value in showingPreview = value }
            .sheet(isPresented: $showingPreview) {
                if let preview = session.preview {
                    NavigationStack {
                        List {
                            Section("学期") { Text(preview.term) }
                            Section("导入概况") {
                                LabeledContent("课程", value: "\(Set(preview.entries.map(\.name)).count) 门")
                                LabeledContent("排课规则", value: "\(preview.entries.count) 条")
                                DatePicker("首周周一", selection: $startDate, displayedComponents: .date)
                                    .disabled(knownStartDate || !termsLoaded)
                                if !knownStartDate { Text("请核对并选择学期第一周的周一。") .font(.footnote) }
                            }
                            Section("课表单元格") {
                                ForEach(preview.entries) { entry in
                                    VStack(alignment: .leading) {
                                        Text("星期\(entry.weekday)").font(.headline)
                                        Text(entry.name)
                                        Text("第\(entry.startPeriod)–\(entry.endPeriod)节 · \(entry.weeks.map(String.init).joined(separator: ","))周")
                                            .font(.footnote)
                                        if let teacher = entry.teacher { Text(teacher).font(.footnote) }
                                        if let classroom = entry.classroom { Text(classroom).font(.footnote) }
                                        if let classLabel = entry.classLabel { Text(classLabel).font(.footnote) }
                                    }
                                }
                            }
                            if !preview.notes.isEmpty { Section("备注") { ForEach(preview.notes, id: \.self) { Text($0) } } }
                            Section {
                                Text("导入会保留手动课程；如果与已有排课存在无法区分的重复，导入会停止并提示核对。")
                                Button("确认导入") { confirmingImport = true }
                                    .disabled(!termsLoaded || importing || preview.entries.isEmpty)
                            }
                        }
                        .navigationTitle("课表预览")
                        .toolbar { Button("关闭") { showingPreview = false } }
                        .task { await loadTerm(preview.term) }
                        .confirmationDialog("确认导入此学期课表？", isPresented: $confirmingImport) {
                            Button("导入") { Task { await importTimetable(preview) } }
                            Button("取消", role: .cancel) { }
                        } message: { Text("将上传预览中的课程数据，不会上传教务网页或登录信息。") }
                    }
                }
            }
        }
        .onDisappear { session.close() }
        .onChange(of: state.authenticationRevision) { _, _ in session.close(); dismiss() }
    }

    private func loadTerm(_ term: String) async {
        termsLoaded = false
        do {
            let terms: [TermInfo] = try await state.api.request("GET", path: "/api/v1/terms", body: nil,
                                                                preserveSessionOnPasswordError: false)
            let formatter = DateFormatter()
            formatter.calendar = Calendar(identifier: .gregorian)
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
            formatter.dateFormat = "yyyy-MM-dd"
            if let value = terms.first(where: { $0.sourceTermID == term })?.startDate,
               let date = formatter.date(from: value) {
                startDate = date
                knownStartDate = true
            } else { knownStartDate = false }
            termsLoaded = true
        } catch { session.message = "无法读取学期配置：\(error.localizedDescription)" }
    }

    private func importTimetable(_ preview: AcademicTimetablePage) async {
        struct Payload: Encodable {
            let term: String; let week: String; let entries: [AcademicTimetableEntry]
            let notes: [String]; let startDate: String
        }
        let revision = state.authenticationRevision
        guard (try? state.requireCurrentAccount(revision: revision)) != nil else { return }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        formatter.dateFormat = "yyyy-MM-dd"
        let payload = Payload(term: preview.term, week: preview.week, entries: preview.entries,
                              notes: preview.notes, startDate: formatter.string(from: startDate))
        guard let data = try? JSONEncoder().encode(payload),
              let id = try? state.beginTimetableImport(revision: revision) else { return }
        importing = true
        defer { importing = false }
        do {
            let result: TimetableImportResult = try await state.api.request("POST", path: "/api/v1/timetable/import-portal",
                                                                            body: data, preserveSessionOnPasswordError: false)
            state.acceptTimetableImport(result, id: id)
            showingPreview = false
            session.close()
            dismiss()
        } catch {
            state.markTimetableImportUnconfirmed("导入结果尚不明确，请先核实后再重试。\n\(error.localizedDescription)", id: id)
            showingPreview = false
            session.close()
            dismiss()
        }
    }
}
