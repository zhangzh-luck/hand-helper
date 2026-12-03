#if GRADE_ZOOM_PROTOTYPE
import SwiftUI

/// Isolated test fixture; this view does not read or modify actual grades.
struct GradeZoomPrototypeView: View {
    private struct Sample: Identifiable, Hashable {
        let id: String
        let title: String
        let score: String
    }

    private let samples = [
        Sample(id: "sample-math", title: "示例课程 · 数学", score: "92"),
        Sample(id: "sample-english", title: "示例课程 · 英语", score: "86")
    ]
    @Namespace private var zoomNamespace
    @State private var presented: Sample?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Zoom 转场测试 · 模拟数据")
                .font(.headline)
            Text("全屏呈现与局部导航分别测试；不使用真实成绩。")
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(samples) { sample in
                if #available(iOS 18.0, *) {
                    Button { presented = sample } label: { row(sample, subtitle: "全屏呈现测试") }
                        .buttonStyle(.plain)
                        .matchedTransitionSource(id: "modal-\(sample.id)", in: zoomNamespace)
                } else {
                    Button { presented = sample } label: { row(sample, subtitle: "全屏呈现测试") }
                        .buttonStyle(.plain)
                }
            }
            if #available(iOS 18.0, *), !reduceMotion {
                NavigationLink {
                    detail(samples[0], modal: false)
                        .navigationTransition(.zoom(sourceID: "navigation-\(samples[0].id)", in: zoomNamespace))
                } label: {
                    row(samples[0], subtitle: "分析页内导航对照")
                }
                .buttonStyle(.plain)
                .matchedTransitionSource(id: "navigation-\(samples[0].id)", in: zoomNamespace)
            } else {
                NavigationLink { detail(samples[0], modal: false) } label: {
                    row(samples[0], subtitle: "分析页内导航对照")
                }
                .buttonStyle(.plain)
            }
        }
        .fullScreenCover(item: $presented) { sample in
            if #available(iOS 18.0, *), !reduceMotion {
                NavigationStack { detail(sample, modal: true) }
                    .navigationTransition(.zoom(sourceID: "modal-\(sample.id)", in: zoomNamespace))
            } else {
                NavigationStack { detail(sample, modal: true) }
            }
        }
    }

    private func row(_ sample: Sample, subtitle: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(sample.title).font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(sample.score).font(.title2.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        .contentShape(Rectangle())
    }

    private func detail(_ sample: Sample, modal: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("模拟成绩 · 不含真实数据").font(.footnote).foregroundStyle(.secondary)
                Text(sample.title).font(.title.bold())
                LabeledContent("总评成绩", value: sample.score)
                Text("请检查全屏覆盖、关闭动画及交互手势。")
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("模拟成绩详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if modal {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { presented = nil }
                }
            }
        }
    }
}
#endif
