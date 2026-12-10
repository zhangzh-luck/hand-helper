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

## Navigation glass capsule adaptation

`HandHelperNative/Navigation/SettingsGlassCapsule.swift` adapts the native
`UIGlassEffect` configuration and the separated glass/content ownership ideas
from `submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift`
(`GlassBackgroundView` and `GlassContextExtractableContainer`) and button
geometry from `submodules/TelegramUI/Components/NavigationBarComponent/Sources/NavigationBarComponent.swift`
and `NavigationButtonComponent.swift` at the same revision. The 2026-12-10
adaptation removes ComponentFlow, Display, context-menu extraction, merging,
and in-place animation; it provides standalone UIKit layout and loan interfaces.
The upstream files inspected have no separate copyright headers.

## In-place navigation glass geometry (work in progress)

`SettingsGlassInPlaceMotion.swift` and `SettingsGlassInPlaceAnimator.swift`
adapt the geometry springs, `NavigationBarGlassPulse`, and display-link concept from
`NavigationBarInPlaceAnimation.swift`, `NavigationBarGlassAnimation.swift`,
and `submodules/Display/Source/NavigationTransitionSpring.swift` at the same
revision. The target spring uses response 0.416 and damping 0.75; the reduced
motion materialization spring uses response 0.416 and damping 1. The
2026-12-10 adaptation uses the existing equivalent analytic solver and a local
CADisplayLink. The pulse uses upstream response/bounce values 0.292/0.5,
0.416/0.416 and 0.416/0.5, with height and width delays 0.113 and 0.142 s.
The 2026-12-10 adaptation also adds content materialization and tint state,
and uses the exception-guarded `CAFilter` gaussianBlur bridge on iOS 26+;
older systems fall back without content blur. The visibility transition and
glass behavior have not been validated against Telegram on a device.
`SettingsGlassNavigationRow.swift` integrates these components in the existing
page-owned hosting controller; page transitions first settle in-place motion
and retain the existing view-controller containment and loan mechanism.
## Settings profile interaction (experimental)

The `TelegramProfileCoreList` sources and the upstream-derived sources in
`HandHelperNative/TelegramProfile` are from Telegram-iOS commit
`4334a025cfdfcbf10ed5d98d5f07914797e7c19f`: CoreList, ProfileModel,
ProfileMotion, ProfileScreen and Display. They remain under the project's
GPL-2.0-or-later terms. Telegram account, media and UI dependencies are
replaced by the local settings page adapter. The profile curve is extracted
from `ProfileCollapse.swift`; `ProfileMotionDriver` and the navigation spring
use a normal-speed duration factor in place of Display's private UIKit bridge.
The original upstream test cases for pull, photo and motion are included with
their module imports adapted.

Debug enables `TELEGRAM_PROFILE_V2`; remove that compilation condition to
select the existing settings page. The Release configuration keeps the old
path. `ProfileV2Release` uses Release build settings with the experimental
condition enabled. The native unsigned workflow's manual `profile_v2` input
selects that configuration and a distinct artifact name; automatic runs keep
ordinary Release. The downloaded upstream checkout and archive are research material and
are excluded by the repository's `.gitignore`.

The adapter also includes upstream `ProfileCollapse`, `ProfileHeaderLayout`,
`ProfileSuctionShape` and `ProfileSuctionView`. Suction is opt-in: it is not
drawn until the host supplies a reliable cutout rectangle in page coordinates.
The photo, title and settings content share the `ProfilePageMotion` recording;
the local photo uses a persistent UIKit blur rather than Telegram's media list.
