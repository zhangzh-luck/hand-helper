#if GRADE_ZOOM_PROTOTYPE
import SwiftUI

/// An isolated fixture inside the real analysis tab; no production grade data is used.
struct GradeZoomPrototypeView: View {
    @ObservedObject var state: AppState

    var body: some View {
        NavigationLink("成绩 Zoom 与工具栏测试") {
            GradeZoomPrototypePage(state: state)
        }
    }
}

private struct GradeZoomPrototypePage: View {
    private struct Sample: Identifiable, Hashable {
        let id: String
        let title: String
        let score: String
    }

    private enum Mode: String, CaseIterable, Identifiable {
        case modal = "A · 全屏呈现"
        case navigation = "B · 共享导航"
        var id: String { rawValue }
    }

    @ObservedObject var state: AppState
    private let samples = [
        Sample(id: "math", title: "示例课程 · 数学", score: "92"),
        Sample(id: "english", title: "示例课程 · 英语", score: "86")
    ]
    @Namespace private var namespace
    @State private var mode: Mode = .modal
    @State private var hideDetailTabBar = true
    @State private var modalSample: Sample?
    @State private var navigationSample: Sample?
    @State private var term = "2025-2026-2"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("成绩分析").font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                Text("独立原型 · 仅使用模拟数据").font(.footnote).foregroundStyle(.secondary)
                Button("退出原型") { dismiss() }.font(.footnote)
                Picker("转场对照", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                if mode == .navigation {
                    Toggle("详情隐藏 TabBar", isOn: $hideDetailTabBar)
                }
                overview
                Text("课程成绩").font(.title2.bold())
                ForEach(samples) { sample in source(sample) }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 32)
        }
        .modifier(PrototypeTopEdge())
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    ForEach(["2025-2026-2", "2025-2026-1"], id: \.self) { value in
                        Button(value) { term = value }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(term)
                        Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                    }
                }
                .accessibilityLabel("选择模拟学期，当前\(term)")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {} label: { Image(systemName: "arrow.clockwise") }
                    .accessibilityLabel("刷新模拟成绩")
            }
        }
        .fullScreenCover(item: $modalSample) { sample in
            if #available(iOS 18.0, *), !reduceMotion {
                NavigationStack { detail(sample, modal: true) }
                    .navigationTransition(.zoom(sourceID: sample.id, in: namespace))
            } else {
                NavigationStack { detail(sample, modal: true) }
            }
        }
        .navigationDestination(item: $navigationSample) { sample in
            if #available(iOS 18.0, *), !reduceMotion {
                navigationDetail(sample)
                .navigationTransition(.zoom(sourceID: sample.id, in: namespace))
            } else {
                navigationDetail(sample)
            }
        }
    }

    private func navigationDetail(_ sample: Sample) -> some View {
        detail(sample, modal: false)
            .background {
                if hideDetailTabBar {
                    TabBarHiddenNavigationDestination(state: state, tab: .analysis) {
                        Color.clear.frame(width: 0, height: 0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
            }
    }

    @ViewBuilder private func source(_ sample: Sample) -> some View {
        if #available(iOS 18.0, *) {
            sourceButton(sample).matchedTransitionSource(id: sample.id, in: namespace)
        } else {
            sourceButton(sample)
        }
    }

    private func sourceButton(_ sample: Sample) -> some View {
        Button {
            if mode == .modal { modalSample = sample } else { navigationSample = sample }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(sample.title).font(.headline)
                    Text("模拟课程 · 正常考试").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(sample.score).font(.title2.weight(.semibold))
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 90, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("成绩概览").font(.headline)
            HStack {
                metric("平均成绩", "89")
                metric("平均绩点", "3.8")
                metric("课程", "2")
                metric("学分", "6")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detail(_ sample: Sample, modal: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                card {
                    Text(sample.title).font(.title2.bold())
                    Text("2025–2026 学年 · 第 2 学期").foregroundStyle(.secondary)
                    HStack {
                        metric("总评", sample.score)
                        metric("学分", "3.0")
                        metric("绩点", "4.0")
                    }
                    Text("正常考试 · 必修").font(.subheadline).foregroundStyle(.secondary)
                }
                card {
                    Text("成绩构成").font(.headline)
                    LabeledContent("平时成绩", value: "90")
                    ProgressView(value: 0.9)
                    LabeledContent("期末成绩", value: sample.score)
                    ProgressView(value: Double(sample.score).map { $0 / 100 } ?? 0)
                }
                card {
                    Text("教学信息").font(.headline)
                    Label("示例教师", systemImage: "person.crop.circle")
                    Text("根据模拟课表匹配，仅供参考").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding(20)
            .frame(maxWidth: 1060)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("成绩详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if modal {
                ToolbarItem(placement: .topBarLeading) {
                    Button { modalSample = nil } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("返回")
                }
            }
        }
    }

    private func card<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

private struct PrototypeTopEdge: ViewModifier {
    @ViewBuilder func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            content
        }
    }
}
#endif
