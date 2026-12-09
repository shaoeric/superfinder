#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FAILED=0
fail() { echo "FAIL $1"; FAILED=1; }

CORE="Sources/Scroll/Core/ScrollDirection.swift"
INVERTER="Sources/Scroll/Core/ScrollEventInverter.swift"
JOURNAL="Sources/Scroll/Core/ScrollFlipJournal.swift"
TAP="Sources/Scroll/Service/ScrollEventTap.swift"
SERVICE="Sources/Scroll/Service/ScrollDirectionService.swift"
VIEW="Sources/Scroll/UI/ScrollDirectionSettingsView.swift"
STATUS="Sources/Host/StatusBarController.swift"
SETTINGS="Sources/Host/SettingsWindowController.swift"
PIN="Sources/Screenshot/UI/PinnedImageWindow.swift"

for file in "$CORE" "$INVERTER" "$JOURNAL" "$TAP" "$SERVICE" "$VIEW"; do
  [[ -f "$file" ]] || fail "缺少 $file"
done

# Both devices must be configurable independently with the three modes.
for mode in 'case system' 'case classic' 'case natural'; do
  grep -q "$mode" "$CORE" || fail "滚动模式缺少 $mode"
done
grep -q 'case mouse' "$CORE" || fail "滚动设置缺少鼠标"
grep -q 'case trackpad' "$CORE" || fail "滚动设置缺少触控板"
grep -q 'mouseMode' "$CORE" || fail "滚动设置没有独立的鼠标模式"
grep -q 'trackpadMode' "$CORE" || fail "滚动设置没有独立的触控板模式"

# Persistence: every field is read back and written on every change.
for key in 'scrollDirection.enabled' 'scrollDirection.mouse' 'scrollDirection.trackpad'; do
  grep -q "$key" "$CORE" || fail "滚动设置未持久化 $key"
done
grep -q 'init(defaults: UserDefaults)' "$CORE" || fail "滚动设置没有从 UserDefaults 读取"
grep -q 'func persist(to defaults: UserDefaults)' "$CORE" || fail "滚动设置没有写入 UserDefaults"
grep -q 'defaults.set(isEnabled' "$CORE" || fail "启用开关没有持久化"
grep -q 'newConfiguration.persist(to: defaults)' "$SERVICE" || fail "修改设置后没有立即持久化"
grep -q 'ScrollDirectionService.shared.start()' Sources/Host/AppDelegate.swift || fail "启动时没有读取滚动设置"

# The tap must only rewrite direction, never create or re-encode events.
grep -q 'CGEvent.tapCreate' "$TAP" || fail "没有创建事件 tap"
grep -q '.cgSessionEventTap' "$TAP" || fail "事件 tap 不是 session 级"
grep -q '.headInsertEventTap' "$TAP" || fail "事件 tap 不是前插"
grep -q 'AXIsProcessTrusted' "$SERVICE" || fail "没有检查辅助功能权限"
grep -q 'isDirectionInvertedFromDevice' "$TAP" || fail "没有读取系统自然滚动方向"
grep -q 'ScrollEventInverter.invert(event)' "$TAP" || fail "事件 tap 没有翻转 delta"
grep -q 'ScrollHIDEventInverter.invert(event)' "$TAP" || fail "事件 tap 没有翻转内嵌 HID（Safari 会不生效）"
grep -q 'ScrollFlipJournal.shared.record' "$TAP" || fail "事件 tap 没有记录翻转时间戳"
if grep -R -n 'CGEvent(scrollWheelEvent2Source' "$TAP" "$SERVICE" >/dev/null 2>&1; then
  fail "滚动方向不应新建 CGEvent"
fi
if grep -R -n 'NSImage\|NSBitmapImageRep\|CGContext' "$TAP" "$INVERTER" >/dev/null 2>&1; then
  fail "滚动翻转不应绘制或重编码任何内容"
fi

# Line deltas must be written before point deltas, otherwise macOS recomputes
# the pixel delta from the line delta and the event is left half inverted.
LINE_LINE="$(grep -n 'setIntegerValueField(.scrollWheelEventDeltaAxis1' "$INVERTER" | head -1 | cut -d: -f1)"
POINT_LINE="$(grep -n 'setIntegerValueField(.scrollWheelEventPointDeltaAxis1' "$INVERTER" | head -1 | cut -d: -f1)"
if [[ -n "$LINE_LINE" && -n "$POINT_LINE" && "$LINE_LINE" -ge "$POINT_LINE" ]]; then
  fail "必须先写线 delta 再写像素 delta（否则会被 macOS 重算）"
fi

# Absolute direction: the macOS natural-scrolling switch must not be edited.
if grep -R -n 'swipescrolldirection' Sources >/dev/null 2>&1; then
  fail "不应改写 macOS 的全局自然滚动设置"
fi

# Picked direction must reach both entry points.
grep -q '滚动方向' "$STATUS" || fail "菜单栏缺少滚动方向入口"
grep -q 'ScrollDirectionMode.allCases' "$STATUS" || fail "菜单栏没有按设备列出方向"
grep -q 'ScrollDirectionSettingsView' "$SETTINGS" || fail "设置窗口没有滚动方向设置区"
grep -q 'grantButton' "$VIEW" || fail "设置区缺少辅助功能授权入口"
grep -q 'case .active' "$VIEW" || fail "设置区没有显示生效状态"

# The pin must keep its physical zoom direction.
grep -q 'ScrollFlipJournal.shared.consume' "$PIN" || fail "贴图缩放没有撤销全局翻转"

# Packaging and test wiring.
grep -q 'SCROLL_SOURCES' scripts/build.sh || fail "构建脚本没有编译 Sources/Scroll"
grep -q -- '-framework IOKit' scripts/build.sh || fail "构建脚本没有链接 IOKit（内嵌 HID 翻转）"
grep -q 'Sources/Scroll/Core/\*.swift' scripts/run-tests.sh || fail "单元测试没有编译滚动核心"
grep -q 'ScrollDirectionSettingsView.swift' scripts/run-ui-tests.sh || fail "UI 测试没有编译滚动设置区"

HOST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info-Host.plist)"
HOST_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info-Host.plist)"
EXT_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info-Extension.plist)"
EXT_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' Resources/Info-Extension.plist)"
[[ "$HOST_VERSION" == "$EXT_VERSION" ]] || fail "主程序与扩展版本不一致"
[[ "$HOST_BUILD" == "$EXT_BUILD" ]] || fail "主程序与扩展构建号不一致"
grep -q "版本 $HOST_VERSION" "$SETTINGS" || fail "设置窗口版本号不是 $HOST_VERSION"
grep -q "当前版本：$HOST_VERSION" README.md || fail "README 版本号不是 $HOST_VERSION"

if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
echo "滚动方向检查通过：独立鼠标/触控板模式、即时持久化、session 事件 tap、线/像素/定点 delta 与内嵌 HID 翻转、菜单/设置双入口、辅助功能状态、贴图缩放不受影响。"
