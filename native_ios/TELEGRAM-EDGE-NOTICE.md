# Telegram EdgeEffect adaptation

Source: Telegram-iOS, https://github.com/TelegramMessenger/Telegram-iOS,
revision `4334a025cfdfcbf10ed5d98d5f07914797e7c19f`, GPL-2.0-or-later.

`HandHelperNative/Navigation/TelegramEdgeEffect.swift` adapts the EdgeEffectView,
VariableBlurEffect and VariableBlurView from
`submodules/TelegramUI/Components/EdgeEffect/Sources/EdgeEffect.swift`.
The ComponentFlow component wrapper and unrelated EdgeMaskView were removed.
Drawing and immediate-transition interfaces are implemented in TelegramEdgeSupport.swift.

`TelegramEdgeRuntime/TelegramEdgeRuntime.m` adapts the backdrop creation concept from
`submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/LegacyGlassView.swift`
and the variable blur factory from
`submodules/UIKitRuntimeUtils/Source/UIKitRuntimeUtils/UIKitUtils.m` and its header.
The 2026-12-09 adaptation adds selector checks, Objective-C exception handling and fallback.
The source files inspected at that revision contain no separate copyright header.
Original upstream copyright and license notices, where present, remain applicable.
