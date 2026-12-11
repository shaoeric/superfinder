#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FAILED=0
fail() {
  echo "截屏功能检查失败：$1" >&2
  FAILED=1
}

CONTROLLER="Sources/Screenshot/UI/ScreenshotController.swift"
PIN="Sources/Screenshot/UI/PinnedImageWindow.swift"
ANNOTATION="Sources/Screenshot/Core/Annotation.swift"
PALETTE="Sources/Screenshot/UI/ColorPalettePanel.swift"
TOOLBAR="Sources/Screenshot/UI/CaptureToolbar.swift"
HUD="Sources/Screenshot/UI/CaptureHUD.swift"
OVERLAY="Sources/Screenshot/UI/CaptureOverlayWindow.swift"

# Text editing must only auto-commit on a new mouse-down, never on the
# mouse-up of the click that opened the editor (which used to flash and close).
# NOTE: any "producer | grep -q" under pipefail is racy (grep -q exits early and
# the producer dies of SIGPIPE). Capture first, then use a here-string.
TEXT_COMMIT_BODY="$(grep -B8 'textEditor.commitNow()' "$CONTROLLER" || true)"
if ! grep -q 'event.type == .leftMouseDown' <<<"$TEXT_COMMIT_BODY"; then
  fail "文本编辑未按鼠标按下事件提交，可能再次出现闪退"
fi

# Rectangle rotation handle must stay at the top-left, away from delete.
if ! grep -q 'x: -shape.halfWidth - 22' "$ANNOTATION"; then
  fail "矩形旋转柄不在左上角"
fi

# Clipboard copy shortcut and toolbar action.
if ! grep -q 'case 8: // C' "$CONTROLLER"; then
  fail "截图编辑器缺少 ⌘C 处理"
fi
if ! grep -q 'doc.on.doc' "$TOOLBAR"; then
  fail "工具栏缺少复制图片按钮"
fi

# Copying a normal screenshot exits the session like Esc, while copying from
# a live pin editor must keep that editor open.
COPY_BODY="$(awk '/private func copySelectionToPasteboard/{flag=1} flag{print} flag&&/^    }$/{exit}' "$CONTROLLER")"
if ! grep -q 'editingPin != nil' <<<"$COPY_BODY"; then
  fail "⌘C 没有区分截图模式与贴图编辑模式"
fi
if ! grep -q 'cleanup(restoreApp: true)' <<<"$COPY_BODY"; then
  fail "截图模式 ⌘C 复制后没有退出截屏"
fi

# Pinned image context menu and Cmd+C path.
if ! grep -q '显示工具条' "$PIN"; then
  fail "贴图右键菜单缺少「显示工具条」"
fi
if ! grep -q '复制贴图' "$PIN"; then
  fail "贴图右键菜单缺少「复制贴图」"
fi

# ⌘C copies the selected text when there is one and the bitmap otherwise.
# Both the key path and the menu read LiveTextPolicy.pinCopyTarget, so the
# shortcut and the shortcut label can never disagree.
if ! grep -q '复制选中文本' "$PIN" || ! grep -q '复制全部文本' "$PIN" || ! grep -q '识别结果' "$PIN"; then
  fail "贴图右键菜单缺少选中文本/全部文本/识别结果"
fi
PIN_KEY_BODY="$(awk '/override func performKeyEquivalent/,/^    }$/' "$PIN")"
if ! grep -q 'onCopy?()' <<<"$PIN_KEY_BODY"; then
  fail "贴图 ⌘C 没有走统一复制入口"
fi
if ! grep -qF 'onCopy = { [weak self] in self?.performCopyShortcut() }' "$PIN"; then
  fail "贴图 ⌘C 没有接入复制目标策略"
fi
if ! grep -qF 'pinCopyTarget(hasSelection:' Sources/Screenshot/Core/LiveTextPolicy.swift; then
  fail "缺少 ⌘C 复制文本/图片的目标策略"
fi
if ! grep -qF 'pinCopyTarget(hasSelection: textOverlay.hasSelection)' "$PIN"; then
  fail "贴图 ⌘C 没有按选区选择复制目标"
fi
if grep -q '⌘C always copies' "$PIN" Sources/Screenshot/Core/LiveTextPolicy.swift; then
  fail "贴图仍在假定 ⌘C 只复制图片"
fi
# A selection must never fall back to the whole transcript.
if grep -q 'copyAllText()' <<<"$(awk '/func copySelectedText/,/^    }$/' "$PIN")"; then
  fail "复制选中文本在没有选区时会退回复制全部文本"
fi

# The text layer draws its own highlight and uses one geometry model for the
# cursor, hit testing and the selection, so they can never disagree.
TEXT_MODEL="Sources/Screenshot/Core/TextSelectionModel.swift"
TEXT_VIEW="Sources/Screenshot/UI/PinTextOverlayView.swift"
if [[ ! -f "$TEXT_MODEL" || ! -f "$TEXT_VIEW" ]]; then
  fail "缺少贴图选字的几何模型或覆盖层"
fi
if ! grep -q 'func resetCursorRects' "$TEXT_VIEW" || ! grep -q 'cursor: .iBeam' "$TEXT_VIEW"; then
  fail "文字覆盖层没有用同一份几何设置 I-beam 光标"
fi
if ! grep -q 'func hitTest' "$TEXT_VIEW" || ! grep -q 'lineIndex(at:' "$TEXT_VIEW"; then
  fail "文字覆盖层没有用同一份几何做命中判断"
fi
# The text layer must never take keyboard focus, or ⌘C/Esc would stop reaching
# the pin's tracking view the moment a selection starts.
if ! grep -q 'override var acceptsFirstResponder: Bool { false }' "$TEXT_VIEW"; then
  fail "文字覆盖层会抢走键盘焦点，⌘C 可能不再复制选中文本"
fi
if ! grep -q 'acceptsFirstMouse' "$TEXT_VIEW"; then
  fail "非活动贴图上的第一次点字会被吞掉"
fi
if ! grep -q 'TextRecognitionService.shared.recognize' Sources/Screenshot/UI/PinnedImageWindow.swift; then
  fail "贴图文字没有使用本地 Vision 识别"
fi
if ! grep -q 'Vision ' scripts/build.sh; then
  fail "构建脚本没有链接 Vision"
fi
if grep -n 'Timer\|CADisplayLink\|CVDisplayLink' "$TEXT_VIEW" Sources/Screenshot/Service/TextRecognitionService.swift "$PIN" >/dev/null 2>&1; then
  fail "文字识别引入了定时器/轮询"
fi
# The screenshot editor keeps its original tool set; text selection is pin-only.
if grep -q 'case selectText' Sources/Screenshot/UI/CaptureHUD.swift; then
  fail "截图编辑界面仍在提供选字工具"
fi
if grep -q '复制选中文本' Sources/Screenshot/UI/CaptureToolbar.swift; then
  fail "截图工具栏仍在提供文字复制按钮"
fi
if ! grep -q 'performKeyEquivalent' "$PIN"; then
  fail "贴图缺少 ⌘C 快捷键处理"
fi

# Pinned images zoom with the wheel. Zoom only changes the window/layer
# geometry: the bitmap stays the same CGImage, so a round trip cannot resample
# it and 100% stays pixel-for-pixel.
if [[ ! -f Sources/Screenshot/Core/PinZoom.swift ]]; then
  fail "缺少贴图缩放计算"
fi
if ! grep -q 'static func windowSize' Sources/Screenshot/Core/PinZoom.swift; then
  fail "贴图缩放没有把窗口尺寸对齐到整点"
fi
if ! grep -q 'override func scrollWheel' "$PIN" || ! grep -q 'override func magnify' "$PIN"; then
  fail "贴图没有滚轮/捏合缩放"
fi
if ! grep -qF 'imageLayer.frame = CGRect(origin: .zero, size: imageDisplaySize)' "$PIN"; then
  fail "贴图缩放把位图拉伸到窗口，100% 不再逐像素"
fi
if ! grep -qF 'size: PinZoom.windowSize(for: pointSize, zoom: 1)' "$PIN"; then
  fail "新贴图没有对齐到精确点尺寸"
fi
ZOOM_BODY="$(awk '/func setZoomScale/,/^    }$/' "$PIN")$(awk '/private func applyZoomGeometry/,/^    }$/' "$PIN")"
if grep -q 'NSImage\|NSBitmapImageRep\|CGContext\|resized' <<<"$ZOOM_BODY"; then
  fail "贴图缩放重绘了位图，来回缩放会累积损失"
fi
if ! grep -q 'imagePoint(convert(event.locationInWindow' "$TEXT_VIEW"; then
  fail "缩放后选字没有换算鼠标坐标"
fi

# Text tool must draw the Latin letter T, never a localized text glyph.
if ! grep -q 'enum TextToolIcon' "$TOOLBAR" || ! grep -q 'path.lineWidth = 1.5' "$TOOLBAR"; then
  fail "文本工具没有使用自绘的拉丁字母 T"
fi

# Rectangles use a filled/outline switch; mosaic rendering was removed.
if ! grep -q 'var filled: Bool' "$ANNOTATION"; then
  fail "矩形缺少 filled 填充状态"
fi
if grep -RIn 'mosaic\|Mosaic' Sources/Screenshot >/dev/null 2>&1; then
  fail "矩形仍在引用已移除的马赛克实现"
fi
if ! grep -q 'rectFillControl' "$TOOLBAR"; then
  fail "矩形属性栏缺少非填充/填充切换"
fi

# Latest picked color becomes the default for subsequent annotations.
if ! grep -q 'defaults.rectangleColor = color' "$CONTROLLER" \
   || ! grep -q 'defaults.lineColor = color' "$CONTROLLER" \
   || ! grep -q 'defaults.textColor = color' "$CONTROLLER"; then
  fail "颜色没有同步到后续标注的默认值"
fi

# Copy feedback and persistent pins above the overlay.
if ! grep -q 'ScreenshotToast.shared.show' "$CONTROLLER" \
   || ! grep -q 'showCopyToast' "$CONTROLLER"; then
  fail "复制缺少可见提示"
fi
COMPOSITE_BODY="$(awk '/private func compositePins/{flag=1} flag{print} flag&&/^    }$/{exit}' "$CONTROLLER")"
if ! grep -q 'ScreenCompositor.pinOverlays' <<<"$COMPOSITE_BODY" \
   || ! grep -q 'let placements = pins' <<<"$COMPOSITE_BODY"; then
  fail "新截图没有把已有贴图（自有 pin 列表）合成进基础截图"
fi
if grep -v '^ *//' <<<"$COMPOSITE_BODY" | grep -q 'NSApp.orderedWindows'; then
  fail "贴图合成依赖 NSApp.orderedWindows，跨屏贴图会从新截图里消失"
fi
if ! grep -q 'static func pinOverlays' Sources/Screenshot/Core/ScreenCompositor.swift; then
  fail "贴图合成缺少可测试的 pinOverlays"
fi

# Esc closes and frees a focused pin.
if ! grep -q 'override func cancelOperation' "$PIN" \
   || ! grep -q 'keyCode == 53' "$PIN"; then
  fail "贴图缺少 Esc 关闭处理"
fi
if ! grep -q 'editingSession = nil' "$PIN"; then
  fail "关闭贴图没有释放编辑会话内存"
fi

# An inactive pinned window must accept the first click for dragging.
if ! grep -q 'acceptsFirstMouse' "$PIN"; then
  fail "贴图窗口首击不能直接拖拽"
fi

# Screenshot toolbar is a fixed light #EBEBEB surface with dark chrome.
if ! grep -q 'srgbRed: 235.0 / 255.0' "$TOOLBAR"; then
  fail "工具栏背景不是 #EBEBEB"
fi
if ! grep -q 'static let backgroundColor' "$TOOLBAR"; then
  fail "工具栏缺少可复用的浅色背景定义"
fi

# Selection is aided by a full-screen crosshair, updated by mouse events only.
if ! grep -q 'func showCrosshair' "$OVERLAY" || ! grep -q 'crosshairLayer' "$OVERLAY"; then
  fail "框选阶段缺少十字辅助线"
fi
if ! grep -q 'showCrosshair' "$CONTROLLER"; then
  fail "控制器没有更新十字辅助线"
fi
MOUSE_MOVED_BODY="$(awk '/private func mouseMoved/{flag=1} flag{print} flag&&/^    }$/{exit}' "$CONTROLLER")"
if ! grep -q 'showCrosshair' <<<"$MOUSE_MOVED_BODY"; then
  fail "鼠标移动没有更新十字辅助线"
fi
if grep -q 'updateHUD()' <<<"$MOUSE_MOVED_BODY"; then
  fail "鼠标移动仍在重绘 HUD"
fi

# HUD keeps only the size text plus an unlabeled color chip.
if grep -Eq '坐标|RGB' "$HUD"; then
  fail "HUD 仍在渲染鼠标坐标或颜色文本"
fi
if ! grep -q '尺寸' "$HUD"; then
  fail "HUD 未保留选区尺寸"
fi
if ! grep -q 'hudColorSwatch' "$HUD" || ! grep -q 'func updateColor' "$HUD"; then
  fail "HUD 缺少鼠标颜色色块"
fi
if ! grep -q 'srgbRed: 235.0 / 255.0' "$HUD"; then
  fail "HUD 背景不是 #EBEBEB"
fi

# Plain C copies the current pixel color outside text entry, using the shared
# uppercase hex formatter, and reports the value.
if ! grep -q 'case "c":' "$CONTROLLER" || ! grep -q 'copyCurrentPickColor' "$CONTROLLER"; then
  fail "截图器缺少 C 键取色复制"
fi
if ! grep -q 'ColorHex.string' "$CONTROLLER"; then
  fail "取色复制没有使用十六进制格式化"
fi
if ! grep -q '已复制取色值' "$CONTROLLER"; then
  fail "取色复制缺少可见反馈"
fi
if ! grep -q 'tool != .text' "$CONTROLLER"; then
  fail "C 键取色没有排除文本标注模式"
fi

# Color palette must be above the overlay/toolbar window level.
if ! grep -q 'screenSaver.rawValue + 3' "$PALETTE"; then
  fail "取色板窗口层级不够高"
fi

# A missing NSHighResolutionCapable flag drops the whole app into 1x mode:
# a 2x captured bitmap is then drawn through a 1x window backing store and the
# pinned image looks blurred and "compressed" on a Retina display.
if ! plutil -p Resources/Info-Host.plist | grep -q '"NSHighResolutionCapable" => true'; then
  fail "Info.plist 未声明 NSHighResolutionCapable，贴图会按 1x 渲染而发虚"
fi

# A capture smaller than the requested size must keep its native pixels.
if ! grep -q 'source.width >= pixels.width' Sources/Screenshot/Core/CapturedScreen.swift; then
  fail "截图可能被放大插值，贴图会发虚"
fi
if ! grep -q 'func resampled' Sources/Screenshot/Core/CapturedScreen.swift; then
  fail "截图缺少受控的降采样实现"
fi

# A pin sized from the raw (fractional) selection stretches its bitmap by a
# fraction of a pixel, which softens the whole image. It must be sized from
# the composed bitmap instead.
if ! grep -q 'ScreenshotComposer.displayPointSize' "$CONTROLLER"; then
  fail "贴图没有按位图反推点尺寸，整张图会被重采样发虚"
fi
if ! grep -q 'static func displayPointSize' Sources/Screenshot/Core/ScreenshotComposer.swift; then
  fail "截图合成器缺少位图对齐的点尺寸计算"
fi

# JPEG saves must not throw away quality on text-heavy screenshots.
if ! grep -q 'kCGImageDestinationLossyCompressionQuality: 1.0' "$CONTROLLER"; then
  fail "JPEG 保存质量不是最高，文字会出现压缩噪点"
fi

# Hover-only UI (tooltips, CSS :hover popovers, custom HUDs) must be frozen
# before any SuperFinder window exists. Showing the full-screen overlay under
# the pointer first sends mouseExited, and activating SuperFinder resigns the
# front app; either one dismisses the hover content before the capture frame.
BEGIN_CAPTURE_BODY="$(awk '/^    func beginCapture\(\)/{flag=1} flag{print} flag&&/^    }$/{exit}' "$CONTROLLER")"
if [[ -z "$BEGIN_CAPTURE_BODY" ]]; then
  fail "找不到 beginCapture，无法确认首帧截屏时机"
fi
CAPTURE_START_LINE="$(grep -n 'captureService.capture(screen: screen)' <<<"$BEGIN_CAPTURE_BODY" | head -n 1 | cut -d: -f1 || true)"
OVERLAY_START_LINE="$(grep -n 'self.createOverlays()' <<<"$BEGIN_CAPTURE_BODY" | head -n 1 | cut -d: -f1 || true)"
if [[ -z "$CAPTURE_START_LINE" || -z "$OVERLAY_START_LINE" ]]; then
  fail "beginCapture 缺少首帧截屏或覆盖窗创建"
elif (( CAPTURE_START_LINE >= OVERLAY_START_LINE )); then
  fail "首帧截屏发生在覆盖窗显示之后，hover/提示信息会被提前关掉"
fi
if grep -q 'NSApp.activate' <<<"$BEGIN_CAPTURE_BODY"; then
  fail "首帧截屏前激活了 SuperFinder，hover/提示信息会提前消失"
fi

if [[ "$FAILED" -ne 0 ]]; then
  exit 1
fi
echo "截屏功能检查通过：文本编辑/T图标、左上角旋转柄、填充切换、颜色继承、⌘C提示、贴图合成/首击拖拽/Esc释放、取色板、#EBEBEB 工具栏、框选十字线、HUD 色块、C 键取色、⌘C 复制后退出（贴图编辑例外）。"
