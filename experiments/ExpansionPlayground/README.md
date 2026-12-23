# Expansion Playground

这是独立的 iOS 17+ 实验应用。主应用的 XcodeGen 配置、业务路由和 CI 均不引用此目录。独立工作流 `expansion-playground.yml` 在实验目录或该工作流变动时执行全部测试，生成独立的 unsigned IPA。

## 在 Mac 上运行

在仓库根目录执行以下命令。需要 Xcode 及 XcodeGen 2.44.1 或更高版本。

```sh
cd experiments/ExpansionPlayground
xcodegen generate --spec project.yml
open ExpansionPlayground.xcodeproj
```

选择 ExpansionPlayground scheme 和 iPhone 或 iPad 模拟器。用 ⌘R 运行 Demo，⌘U 执行独立测试。也可打开 Demo/ExpansionPlaygroundApp.swift 的预览。独立 App 不需要账号、网络和业务数据。

## 验收

1. 选择「全屏详情」，点按机器学习卡片。检查卡片从原位展开至容器边界，8 pt 圆角过渡至 0。点击右上角关闭，核对原卡片位置和可点击性。
2. 选择「居中卡片」。目标在当前安全区内居中，最大尺寸 420 × 520 pt，圆角 22 pt。检查四周遮罩，点击空白处或关闭按钮收回。
3. 开启慢放。在展开途中点「取消转场」应回到课程卡片，在收回途中取消应回到详情。慢放只改变播放速度，弹簧参数不变。
4. 分别交替打开、关闭及取消至少十次。检查是否有残留遮罩、重复按钮、不可点区域或错位。旋转和窗口重排会结束实验并归还来源。
5. 开启「减弱动态效果」后直接切换终态。常速和慢放均不应引入移动动画。

## 适配边界

- Engine 支持容器坐标下的有效正尺寸 CGRect。来源和目标分别使用统一圆角半径，限制在各自短边的一半。目标由调用方提供，不读取主屏幕尺寸。
- 来源为专用槽位中按 frame 布局的真实 UIView。渲染器临时借用它，保留原来的父视图、索引和 frame。来源父视图应保持存活、布局稳定且无缩放旋转。不要传入由外部约束定位的视图或 SwiftUI 的私有视图。目的视图需独立且未挂载。
- 容器销毁、来源即将移除、布局失效时调用 reset()。实验未实现滚动来源追踪、交互式下拉和多层路由。普通卡片使用纯色背景代替玻璃。SwiftUI 详情只在打开时创建，动画交给包装层和 Core Animation。
- 采用 QrStudio 的开启和关闭弹簧（response 0.38 / 0.32，bounce 0），按上游静止阈值确定时长。取消时继承当前值和速度，并沿用当前显隐窗口。向下移动较远时限制顶部超前量，保证中间高度为正。

## 上游归属

Telegram Messenger / Telegram-iOS contributors，固定提交 [4334a025cfdfcbf10ed5d98d5f07914797e7c19f](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f)。本地适配依照 [Telegram 官方 iOS 许可说明](https://telegram.org/apps) 和本项目 [GPL-2.0-or-later](../../native_ios/LICENSE)。固定版本相关源码和模块目录未发现单独的 MIT 授权。

- [NavigationExpansionTransition](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f/submodules/TelegramUI/Components/NavigationExpansionTransition) 提供 ExpansionCurve、ExpansionCurveTests、ExpansionGeometry、ExpansionChoreography 和 NavigationExpansionRendererImpl 的 origin 路径。保留曲线、四边推进、内容等比移动及透明度窗口。删除头像、标签、玻璃及 Telegram 节点依赖。
- [Display/Source](https://github.com/TelegramMessenger/Telegram-iOS/tree/4334a025cfdfcbf10ed5d98d5f07914797e7c19f/submodules/Display/Source) 提供 NavigationTransitionSpring、NavigationSpringCurve、NavigationKeyframes 的采样及带所有权的动画清理，以及 NavigationTransitionCoordinator 的反向接管逻辑。高刷偏好取当前窗口所在屏幕。
- [QrStudioExpansionDestination.swift](https://github.com/TelegramMessenger/Telegram-iOS/blob/4334a025cfdfcbf10ed5d98d5f07914797e7c19f/submodules/TelegramUI/Components/QrStudioScreen/Sources/QrStudioExpansionDestination.swift) 提供弹簧与背景显隐窗口。
