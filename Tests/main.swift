import Foundation
import AppKit
import CoreGraphics

_ = NSApplication.shared

var failureCount = 0
var checkCount = 0

func check(_ condition: @autoclosure () -> Bool, _ message: String, file: String = #file, line: Int = #line) {
    checkCount += 1
    if !condition() {
        failureCount += 1
        print("FAIL [\(file.split(separator: "/").last ?? "?"):\(line)] \(message)")
    }
}

func checkEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String, file: String = #file, line: Int = #line) {
    checkCount += 1
    if lhs != rhs {
        failureCount += 1
        print("FAIL [\(file.split(separator: "/").last ?? "?"):\(line)] \(message): \(lhs) != \(rhs)")
    }
}

let fileManager = FileManager.default
let root = URL(fileURLWithPath: fileManager.currentDirectoryPath, isDirectory: true)
    .appendingPathComponent("build/.test-tmp/test-\(UUID().uuidString)", isDirectory: true)

func makeDirectory(_ url: URL) {
    try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
}

func writeFile(_ url: URL, contents: String) {
    makeDirectory(url.deletingLastPathComponent())
    try? contents.data(using: .utf8)?.write(to: url)
}

func readFile(_ url: URL) -> String? {
    guard let data = try? Data(contentsOf: url) else { return nil }
    return String(data: data, encoding: .utf8)
}

makeDirectory(root)

// MARK: - Path formatting

do {
    let a = URL(fileURLWithPath: "/Users/example/Desktop/报表 1.pdf")
    let b = URL(fileURLWithPath: "/Users/example/项目/源码")
    checkEqual(
        PathFormatter.absolutePaths(for: [a, b]),
        "/Users/example/Desktop/报表 1.pdf\n/Users/example/项目/源码",
        "multi path formatting"
    )
    checkEqual(PathFormatter.absolutePaths(for: [a]), a.path, "single path formatting")
    checkEqual(PathFormatter.absolutePaths(for: []), "", "empty path formatting")
}

// MARK: - Command codec

do {
    let command = MoveCommand(
        action: .moveHere,
        sources: ["/tmp/a.txt", "/tmp/b c.txt"],
        destination: "/tmp/target"
    )
    let data = try! command.encodedData()
    let decoded = try! MoveCommand.decode(data)
    checkEqual(decoded.schema, 1, "command schema")
    checkEqual(decoded.action, .moveHere, "command action")
    checkEqual(decoded.sources, command.sources, "command sources")
    checkEqual(decoded.destination, command.destination, "command destination")
    check(decoded.fileName.hasSuffix(".json"), "command file name suffix")
    check(decoded.fileName.contains(command.id), "command file name id")
    check(MoveCommand.timestamp(fromFileName: decoded.fileName) != nil, "command timestamp parse")
    check(decoded.isExpired == false, "fresh command not expired")

    let terminalCommand = MoveCommand(
        action: .openTerminal,
        sources: ["/tmp"],
        destination: nil
    )
    let terminalDecoded = try! MoveCommand.decode(try! terminalCommand.encodedData())
    checkEqual(terminalDecoded.action, .openTerminal, "terminal command action")
    checkEqual(terminalDecoded.sources, ["/tmp"], "terminal command source")
    checkEqual(terminalDecoded.destination, nil, "terminal command destination")

    let toggleCommand = MoveCommand(
        action: .toggleHiddenFiles,
        sources: [],
        destination: nil
    )
    check(toggleCommand.hasMinimumPayload, "hidden files command has no selection payload requirement")
    check(terminalCommand.hasMinimumPayload, "terminal command needs a source")
    let emptyTerminal = MoveCommand(action: .openTerminal, sources: [], destination: nil)
    check(!emptyTerminal.hasMinimumPayload, "empty terminal command is rejected")
    let toggleDecoded = try! MoveCommand.decode(try! toggleCommand.encodedData())
    checkEqual(toggleDecoded.action, .toggleHiddenFiles, "hidden files command action")
    checkEqual(toggleDecoded.sources, [], "hidden files command has empty sources")
}

// MARK: - Finder hidden files preference

do {
    check(FinderHiddenFiles.isVisible(preferenceValue: NSNumber(value: true)), "hidden files true preference")
    check(!FinderHiddenFiles.isVisible(preferenceValue: NSNumber(value: false)), "hidden files false preference")
    check(!FinderHiddenFiles.isVisible(preferenceValue: nil), "missing hidden files preference defaults to hidden")
    check(FinderHiddenFiles.isVisible(preferenceValue: "YES"), "hidden files string true preference")
    check(!FinderHiddenFiles.isVisible(preferenceValue: "NO"), "hidden files string false preference")
    check(FinderHiddenFiles.isVisible(preferenceValue: 1), "hidden files numeric true preference")
    check(!FinderHiddenFiles.isVisible(preferenceValue: 0), "hidden files numeric false preference")
}

// MARK: - Cut buffer

do {
    let bufferURL = root.appendingPathComponent("cut/cut-buffer.json")
    let store = CutBufferStore(fileURL: bufferURL)

    checkEqual(store.load(), [], "empty cut buffer")
    store.save(paths: ["/tmp/a", "/tmp/b", "/tmp/a"])
    checkEqual(store.load(), ["/tmp/a", "/tmp/b"], "cut buffer dedupe")
    checkEqual(store.count, 2, "cut buffer count")

    try? "not json".data(using: .utf8)?.write(to: bufferURL)
    checkEqual(store.load(), [], "corrupt cut buffer")

    store.save(paths: [])
    checkEqual(store.load(), [], "cleared cut buffer")
}

// MARK: - Menu model

do {
    let items = MenuModel.itemsMenu(selectedCount: 2, cutCount: 0, hiddenFilesVisible: false)
    checkEqual(items.count, 4, "items menu without cut buffer")
    check(items.contains { $0.action == .cutSelection && $0.enabled }, "cut item")
    check(items.contains { $0.action == .copySelectedPaths && $0.enabled }, "copy paths item")
    check(!items.contains { $0.action == .moveCutItemsHere }, "no move-here item without cut buffer")
    check(!items.contains { $0.action == .openTerminalForSelection }, "no terminal item with multi selection")

    if let hiddenItem = items.first(where: { $0.action == .toggleHiddenFiles }) {
        checkEqual(hiddenItem.title, "显示隐藏文件", "item menu shows hidden files")
        checkEqual(hiddenItem.symbolName, "eye", "item menu show symbol")
        check(hiddenItem.enabled, "item menu hidden files toggle enabled")
    } else {
        check(false, "item menu hidden files toggle exists")
    }

    let itemsSingle = MenuModel.itemsMenu(selectedCount: 1, cutCount: 0, hiddenFilesVisible: false)
    checkEqual(itemsSingle.count, 5, "items menu single selection")
    check(itemsSingle.contains { $0.action == .openTerminalForSelection && $0.enabled }, "terminal item for single selection")

    let itemsWithCut = MenuModel.itemsMenu(selectedCount: 1, cutCount: 3, hiddenFilesVisible: false)
    checkEqual(itemsWithCut.count, 6, "items menu with cut buffer and single selection")
    check(itemsWithCut.contains { $0.action == .moveCutItemsHere && $0.title.contains("3") }, "move to selected folder item")
    check(itemsWithCut.contains { $0.action == .openTerminalForSelection }, "terminal item with cut buffer")

    let itemsMulti = MenuModel.itemsMenu(selectedCount: 2, cutCount: 3, hiddenFilesVisible: false)
    check(!itemsMulti.contains { $0.action == .moveCutItemsHere }, "no move-to-selected-folder with multi selection")
    check(!itemsMulti.contains { $0.action == .openTerminalForSelection }, "no terminal item with multi selection")

    let itemsVisible = MenuModel.itemsMenu(selectedCount: 1, cutCount: 0, hiddenFilesVisible: true)
    if let hiddenItem = itemsVisible.first(where: { $0.action == .toggleHiddenFiles }) {
        checkEqual(hiddenItem.title, "不显示隐藏文件", "item menu hides hidden files")
        checkEqual(hiddenItem.symbolName, "eye.slash", "item menu hide symbol")
    } else {
        check(false, "item menu hide hidden files toggle exists")
    }

    let containerEmpty = MenuModel.containerMenu(
        cutCount: 0,
        hasTargetedURL: true,
        hiddenFilesVisible: false
    )
    checkEqual(containerEmpty.count, 5, "container menu empty cut buffer")
    check(containerEmpty.first?.enabled == false, "move item disabled when buffer empty")
    check(containerEmpty.contains { $0.action == .copyTargetedPath && $0.enabled }, "copy current directory item")
    check(containerEmpty.contains { $0.action == .openTerminalHere && $0.enabled }, "open terminal here item")
    check(containerEmpty.contains { $0.action == .toggleHiddenFiles && $0.title == "显示隐藏文件" }, "container menu shows hidden files")
    check(containerEmpty.last?.action == .openSettings, "settings item in container menu")

    let containerWithCut = MenuModel.containerMenu(
        cutCount: 2,
        hasTargetedURL: true,
        hiddenFilesVisible: false
    )
    checkEqual(containerWithCut.count, 6, "container menu with cut buffer")
    check(containerWithCut[0].title.contains("2") && containerWithCut[0].enabled, "move here enabled")
    check(containerWithCut[1].action == .clearCutBuffer, "clear cut item")
    check(containerWithCut.contains { $0.action == .openTerminalHere && $0.enabled }, "terminal item with cut buffer")
    check(containerWithCut.contains { $0.action == .toggleHiddenFiles && $0.title == "显示隐藏文件" }, "container menu hidden files toggle")
    check(containerWithCut.last?.action == .openSettings, "settings item with cut buffer")

    let containerNoTarget = MenuModel.containerMenu(
        cutCount: 2,
        hasTargetedURL: false,
        hiddenFilesVisible: true
    )
    check(containerNoTarget[0].enabled == false, "move here disabled without target")
    check(containerNoTarget.contains { $0.action == .copyTargetedPath && !$0.enabled }, "copy current dir disabled without target")
    check(containerNoTarget.contains { $0.action == .openTerminalHere && !$0.enabled }, "terminal item disabled without target")
    check(containerNoTarget.contains { $0.action == .toggleHiddenFiles && $0.title == "不显示隐藏文件" }, "container menu hides hidden files")
    check(containerNoTarget.contains { $0.action == .openSettings && $0.enabled }, "settings enabled without target")
}

// MARK: - Move engine

func createBaseline() -> (root: URL, source: URL, destination: URL) {
    let base = root.appendingPathComponent("case-\(UUID().uuidString)", isDirectory: true)
    let source = base.appendingPathComponent("source", isDirectory: true)
    let destination = base.appendingPathComponent("destination", isDirectory: true)
    makeDirectory(source)
    makeDirectory(destination)
    return (base, source, destination)
}

do {
    let (_, source, destination) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "hello")

    let plan = try! MoveEngine.makePlan(sources: [file], destinationDirectory: destination)
    checkEqual(plan.validItems.count, 1, "plan valid item count")
    checkEqual(plan.itemsNeedingConflictResolution.count, 0, "plan no conflicts")

    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.movedCount, 1, "move file count")
    check(!fileManager.fileExists(atPath: file.path), "file moved away")
    checkEqual(readFile(destination.appendingPathComponent("a.txt")), "hello", "moved file contents")
}

do {
    let (_, source, destination) = createBaseline()
    let folder = source.appendingPathComponent("folder", isDirectory: true)
    makeDirectory(folder)
    writeFile(folder.appendingPathComponent("nested/b.txt"), contents: "nested")

    let plan = try! MoveEngine.makePlan(sources: [folder], destinationDirectory: destination)
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.movedCount, 1, "move folder count")
    checkEqual(
        readFile(destination.appendingPathComponent("folder/nested/b.txt")),
        "nested",
        "moved folder contents"
    )
    check(!fileManager.fileExists(atPath: folder.path), "folder moved away")
}

do {
    let (_, source, destination) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "new")
    writeFile(destination.appendingPathComponent("a.txt"), contents: "old")

    let plan = try! MoveEngine.makePlan(sources: [file], destinationDirectory: destination)
    checkEqual(plan.itemsNeedingConflictResolution.count, 1, "conflict detected")

    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.movedCount, 1, "keep both moved")
    checkEqual(readFile(destination.appendingPathComponent("a.txt")), "old", "keep both original intact")
    checkEqual(readFile(destination.appendingPathComponent("a 2.txt")), "new", "keep both renamed destination")
}

do {
    let (_, source, destination) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "new")
    writeFile(destination.appendingPathComponent("a.txt"), contents: "old")

    let plan = try! MoveEngine.makePlan(sources: [file], destinationDirectory: destination)
    var trashed: [URL] = []
    let outcome = MoveEngine.execute(plan: plan, resolution: .replace) { url in
        trashed.append(url)
        try fileManager.removeItem(at: url)
    }
    checkEqual(outcome.movedCount, 1, "replace moved")
    checkEqual(trashed.count, 1, "replace trashed existing item")
    checkEqual(readFile(destination.appendingPathComponent("a.txt")), "new", "replace destination content")
}

do {
    let (_, source, _) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "hello")

    let plan = try! MoveEngine.makePlan(sources: [file], destinationDirectory: source)
    checkEqual(plan.skippedItems.count, 1, "same-parent skip")
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    check(fileManager.fileExists(atPath: file.path), "same-parent file stays")
    checkEqual(outcome.skipped.count, 1, "same-parent outcome skipped")
}

do {
    let (_, source, _) = createBaseline()
    let folder = source.appendingPathComponent("folder", isDirectory: true)
    makeDirectory(folder)
    let subfolder = folder.appendingPathComponent("sub", isDirectory: true)
    makeDirectory(subfolder)

    let plan = try! MoveEngine.makePlan(sources: [folder], destinationDirectory: subfolder)
    checkEqual(plan.invalidItems.count, 1, "folder inside itself rejected")
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.failureCount, 1, "folder inside itself failure")
    check(fileManager.fileExists(atPath: folder.path), "source folder untouched")
}

do {
    let (_, source, destination) = createBaseline()
    let missing = source.appendingPathComponent("missing.txt")
    let plan = try! MoveEngine.makePlan(sources: [missing], destinationDirectory: destination)
    checkEqual(plan.invalidItems.count, 1, "missing source invalid")
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.failureCount, 1, "missing source failure")
}

do {
    let (_, source, destination) = createBaseline()
    let notDirectory = destination.appendingPathComponent("file.txt")
    writeFile(notDirectory, contents: "x")
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "a")

    do {
        _ = try MoveEngine.makePlan(sources: [file], destinationDirectory: notDirectory)
        check(false, "destination file should throw")
    } catch {
        check(error is MovePlanError, "destination file error type")
    }
}

do {
    let (_, source, destination) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "a")
    writeFile(destination.appendingPathComponent("a.txt"), contents: "x")
    let unique = MoveEngine.uniqueDestination(for: file, in: destination)
    checkEqual(unique.lastPathComponent, "a 2.txt", "unique file name")

    let folder = source.appendingPathComponent("folder.txt", isDirectory: true)
    makeDirectory(folder)
    makeDirectory(destination.appendingPathComponent("folder.txt"))
    let uniqueFolder = MoveEngine.uniqueDestination(for: folder, in: destination)
    checkEqual(uniqueFolder.lastPathComponent, "folder.txt 2", "unique directory name")
}

do {
    let (_, source, destination) = createBaseline()
    let file = source.appendingPathComponent("a.txt")
    writeFile(file, contents: "a")
    let missing = source.appendingPathComponent("missing.txt")

    let plan = try! MoveEngine.makePlan(sources: [file, missing], destinationDirectory: destination)
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.movedCount, 1, "partial move success count")
    checkEqual(outcome.failureCount, 1, "partial move failure count")
}

do {
    let (_, source, destination) = createBaseline()
    let target = source.appendingPathComponent("target.txt")
    writeFile(target, contents: "target")
    let link = source.appendingPathComponent("link.txt")
    try? fileManager.createSymbolicLink(atPath: link.path, withDestinationPath: target.path)

    let plan = try! MoveEngine.makePlan(sources: [link], destinationDirectory: destination)
    let outcome = MoveEngine.execute(plan: plan, resolution: .keepBoth)
    checkEqual(outcome.movedCount, 1, "symlink moved")
    let movedLink = destination.appendingPathComponent("link.txt")
    check((try? fileManager.destinationOfSymbolicLink(atPath: movedLink.path)) != nil, "moved item is still a symlink")
    check(readFile(target) == "target", "symlink target untouched")
}


// MARK: - Screenshot geometry and memory

func makeTestImage(width: Int, height: Int) -> CGImage {
    let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(
        data: nil,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    ctx.setFillColor(NSColor.red.cgColor)
    ctx.fill(CGRect(x: 0, y: height / 2, width: width, height: height - height / 2))
    ctx.setFillColor(NSColor.blue.cgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
    return ctx.makeImage()!
}

func sampledColor(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8)? {
    guard let captured = try? CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: image.width, height: image.height),
        image: image,
        workingScale: 1
    ) else { return nil }
    guard let color = captured.pixelColor(atScreenPoint: CGPoint(x: x, y: y)) else { return nil }
    return (color.r, color.g, color.b)
}

do {
    check(MemoryBudget.absoluteImageLimit >= 256 * 1024 * 1024, "renderer only has a generous safety ceiling")
    let pixels = MemoryBudget.pixelSize(forPointSize: CGSize(width: 1280, height: 832), scale: 2)
    checkEqual(pixels.width, 2560, "native Retina capture width")
    checkEqual(pixels.height, 1664, "native Retina capture height")
}

do {
    let source = makeTestImage(width: 100, height: 80)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
        image: source,
        workingScale: 1
    )
    let top = captured.pixelColor(atScreenPoint: CGPoint(x: 10, y: 10))
    let bottom = captured.pixelColor(atScreenPoint: CGPoint(x: 10, y: 70))
    check(top?.r ?? 0 > 200 && top?.b ?? 255 < 50, "captured top-left is red")
    check(bottom?.b ?? 0 > 200 && bottom?.r ?? 255 < 50, "captured bottom is blue")

    let crop = captured.croppedImage(forScreenRect: CGRect(x: 0, y: 0, width: 50, height: 20))
    check(crop != nil, "cropped image exists")
    if let crop, let color = sampledColor(crop, x: 10, y: 10) {
        check(color.0 > 200 && color.2 < 50, "cropped top-left stays red")
    } else {
        check(false, "cropped image sampling")
    }
}

do {
    checkEqual(ColorHex.string(r: 235, g: 235, b: 235), "#EBEBEB", "color picker copies uppercase six-digit hex")
    checkEqual(ColorHex.string(r: 0, g: 15, b: 255), "#000FFF", "color picker pads short hex components")
}

do {
    var selection = CaptureSelection(anchor: CGPoint(x: 100, y: 100), current: CGPoint(x: 50, y: 80))
    checkEqual(selection.rect, CGRect(x: 50, y: 80, width: 50, height: 20), "selection normalized from any direction")
    check(selection.handle(at: CGPoint(x: 50, y: 80)) == .topLeft, "top-left handle hit")
    selection.resize(handle: .bottomRight, by: CGPoint(x: 10, y: 5), within: CGRect(x: 0, y: 0, width: 300, height: 300))
    checkEqual(selection.rect, CGRect(x: 50, y: 80, width: 60, height: 25), "selection resize")
    let handles = CaptureSelection(rect: CGRect(x: 100, y: 100, width: 200, height: 100))
    check(handles.handle(at: CGPoint(x: 200, y: 100)) == .top, "whole top edge is a resize target")
    check(handles.handle(at: CGPoint(x: 100, y: 150)) == .left, "whole left edge is a resize target")
    check(handles.handle(at: CGPoint(x: 300, y: 150)) == .right, "whole right edge is a resize target")
    check(handles.handle(at: CGPoint(x: 200, y: 200)) == .bottom, "whole bottom edge is a resize target")
    check(handles.handle(at: CGPoint(x: 296, y: 196)) == .bottomRight, "corner gets a generous hit target")
    check(handles.handle(at: CGPoint(x: 200, y: 160)) == nil, "selection interior is not a handle")
    selection.move(by: CGPoint(x: -100, y: -100), within: CGRect(x: 0, y: 0, width: 300, height: 300))
    checkEqual(selection.rect.origin, CGPoint(x: 0, y: 0), "selection move clamps to screen")
}

do {
    var rect = RectangleShape(center: CGPoint(x: 100, y: 100), size: CGSize(width: 80, height: 40), angle: .pi / 4, filled: false)
    let annotation = Annotation(kind: .rectangle(rect), color: .annotationBlue, lineWidth: 3)
    check(annotation.hitTest(rect.center), "rotated rectangle center hit")
    check(!annotation.hitTest(CGPoint(x: 300, y: 300)), "rotated rectangle far miss")
    let line = Annotation(kind: .line(LineShape(start: CGPoint(x: 10, y: 10), end: CGPoint(x: 100, y: 10), pattern: .solid, startArrow: .none, endArrow: .none)))
    check(line.hitTest(CGPoint(x: 50, y: 12)), "line hit near stroke")
    check(!line.hitTest(CGPoint(x: 50, y: 60)), "line miss far away")
    rect.angle = 0
    _ = rect
}

do {
    let text = TextShape(origin: .zero, text: "第一行\nsecond line", fontName: "", fontSize: 20)
    let size = TextLayout.size(text: text.text, fontName: text.fontName, fontSize: text.fontSize)
    check(size.height > 30, "multiline text measures more than one line")
    check(size.width > 40, "text measures width")
}

// MARK: - Screenshot eraser and history

do {
    let source = makeTestImage(width: 200, height: 120)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 200, height: 120),
        image: source,
        workingScale: 1
    )
    let selection = CaptureSelection(rect: CGRect(x: 0, y: 0, width: 200, height: 120))
    let document = ScreenshotDocument(selection: selection, workingScale: 1,  baseImage: captured.image)
    document.add(Annotation(kind: .line(LineShape(
        start: CGPoint(x: 20, y: 60),
        end: CGPoint(x: 180, y: 60),
        pattern: .solid,
        startArrow: .none,
        endArrow: .none
    )), color: .annotationBlue, lineWidth: 4))
    checkEqual(document.annotations.count, 1, "line added")
    check(document.canUndo, "add created undo entry")

    document.commitEraseStroke(EraseStroke(
        points: [CGPoint(x: 100, y: 60), CGPoint(x: 101, y: 60)],
        brushSize: 16,
        shape: .circle
    ))
    checkEqual(document.annotations.count, 0, "erased line leaves editable list")
    checkEqual(document.frozenAnnotations.count, 1, "erased line is frozen")
    check(document.frozenRaster.image != nil, "frozen raster rendered")
    check(document.frozenRaster.byteCount <= MemoryBudget.absoluteImageLimit, "frozen raster within safety ceiling")

    document.undo()
    checkEqual(document.annotations.count, 1, "undo restores editable line")
    checkEqual(document.frozenAnnotations.count, 0, "undo clears frozen line")
    check(document.frozenRaster.image == nil, "undo releases frozen raster")

    document.redo()
    checkEqual(document.annotations.count, 0, "redo freezes line again")
    checkEqual(document.frozenAnnotations.count, 1, "redo restores frozen line")
}

// MARK: - Delete / rotate / resize hit separation

do {
    let rect = Annotation(
        kind: .rectangle(RectangleShape(center: CGPoint(x: 300, y: 200), size: CGSize(width: 200, height: 120), angle: 0, filled: false)),
        color: .annotationRed,
        lineWidth: 3
    )
    let deletePoint = rect.deleteHandlePoint()
    let rotationPoint = rect.rotationHandlePoint()!
    let topLeft = rect.handlesForEditing()[0]
    let topRight = rect.handlesForEditing()[2]
    check(hypot(deletePoint.x - topRight.x, deletePoint.y - topRight.y) > 21, "delete button clear of corner resize handle")
    check(hypot(deletePoint.x - rotationPoint.x, deletePoint.y - rotationPoint.y) > 21, "delete button clear of rotation handle")
    check(hypot(rotationPoint.x - topLeft.x, rotationPoint.y - topLeft.y) > 21, "rotation handle clear of corner resize handle")
    check(rotationPoint.x < topLeft.x && rotationPoint.y < topLeft.y, "rotation handle sits outside the top-left corner")

    let rotated = Annotation(
        kind: .rectangle(RectangleShape(center: CGPoint(x: 200, y: 160), size: CGSize(width: 140, height: 90), angle: .pi / 6, filled: false)),
        color: .annotationRed,
        lineWidth: 3
    )
    if case .rectangle(let rotatedShape) = rotated.kind, let rotatedHandle = rotated.rotationHandlePoint() {
        let local = rotatedShape.screenToLocal(rotatedHandle)
        check(local.x < -rotatedShape.halfWidth && local.y < -rotatedShape.halfHeight, "rotated rotation handle stays outside the top-left corner")
    } else {
        check(false, "rotated rectangle rotation handle")
    }

    let line = Annotation(
        kind: .line(LineShape(start: CGPoint(x: 50, y: 50), end: CGPoint(x: 250, y: 50), pattern: .solid, startArrow: .none, endArrow: .none)),
        color: .annotationYellow,
        lineWidth: 3
    )
    let lineDelete = line.deleteHandlePoint()
    for endpoint in line.handlesForEditing() {
        check(hypot(lineDelete.x - endpoint.x, lineDelete.y - endpoint.y) > 21, "delete button clear of line endpoint")
    }
}

// MARK: - Annotation coordinate space

do {
    let selection = CGRect(x: 300, y: 200, width: 400, height: 300)
    let local = AnnotationSpace.local(fromScreen: CGPoint(x: 350, y: 240), selection: selection)
    checkEqual(local, CGPoint(x: 50, y: 40), "screen point converts to selection-local")
    let back = AnnotationSpace.screen(fromLocal: local, selection: selection)
    checkEqual(back, CGPoint(x: 350, y: 240), "selection-local point converts back to screen")
    checkEqual(
        AnnotationSpace.screen(fromLocal: CGRect(x: 10, y: 20, width: 30, height: 40), selection: selection),
        CGRect(x: 310, y: 220, width: 30, height: 40),
        "local rect offsets by selection origin once"
    )
}

do {
    // Regression: an off-origin selection must place the annotation exactly
    // under the cursor, not shifted by the selection origin.
    let source = makeTestImage(width: 400, height: 300)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 400, height: 300),
        image: source,
        workingScale: 1
    )
    let selection = CaptureSelection(rect: CGRect(x: 300, y: 200, width: 100, height: 80))
    let document = ScreenshotDocument(selection: selection, workingScale: 1, baseImage: captured.image)
    let localStart = AnnotationSpace.local(fromScreen: CGPoint(x: 320, y: 220), selection: selection.rect)
    document.add(Annotation(
        kind: .line(LineShape(start: localStart, end: CGPoint(x: localStart.x, y: localStart.y + 40), pattern: .solid, startArrow: .none, endArrow: .none)),
        color: .annotationWhite,
        lineWidth: 10
    ))
    check(AnnotationSpace.isConsistent(annotation: document.annotations[0], selection: selection.rect), "annotation stays in selection-local space")
    let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured)
    checkEqual(composed?.width, 100, "off-origin selection composition width")
    if let composed, let color = sampledColor(composed, x: 20, y: 30) {
        check(color.0 > 200 && color.1 > 200 && color.2 > 200, "annotation renders at the local position")
    } else {
        check(false, "off-origin annotation sampling")
    }
}

// MARK: - Drawing gesture uses selection-local coordinates

do {
    // Mirrors what the controller does for a drag: mouse points are screen-local,
    // converted with AnnotationSpace before being stored.
    let selection = CGRect(x: 300, y: 200, width: 200, height: 150)
    let startScreen = CGPoint(x: 350, y: 240)
    let endScreen = CGPoint(x: 390, y: 290)
    let localStart = AnnotationSpace.local(fromScreen: startScreen, selection: selection)
    let localEnd = AnnotationSpace.local(fromScreen: endScreen, selection: selection)
    checkEqual(localStart, CGPoint(x: 50, y: 40), "drag start stored relative to selection")
    checkEqual(localEnd, CGPoint(x: 90, y: 90), "drag end stored relative to selection")

    let rect = CGRect(
        x: min(localStart.x, localEnd.x),
        y: min(localStart.y, localEnd.y),
        width: abs(localEnd.x - localStart.x),
        height: abs(localEnd.y - localStart.y)
    )
    let annotation = Annotation(kind: .rectangle(RectangleShape(
        center: CGPoint(x: rect.midX, y: rect.midY),
        size: rect.size,
        angle: 0,
        filled: false
    )))
    check(AnnotationSpace.isConsistent(annotation: annotation, selection: selection), "drawn annotation stays inside selection space")
    checkEqual(annotation.center, CGPoint(x: 70, y: 65), "annotation center is selection-local")
}

// MARK: - Pointer event geometry

do {
    // The overlay window exactly covers its screen. A click near the top-left
    // of a 1440x900 screen arrives at (20, 880) in the window's bottom-left
    // space; it must map to (20, 20) screen-local.
    let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    checkEqual(
        PointerGeometry.screenLocalPoint(
            eventLocationInWindow: CGPoint(x: 20, y: 880),
            windowFrame: screen,
            screenFrame: screen
        ),
        CGPoint(x: 20, y: 20),
        "pointer maps to top-left screen space"
    )

    // Secondary display to the right of the main display.
    let secondary = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
    checkEqual(
        PointerGeometry.screenLocalPoint(
            eventLocationInWindow: CGPoint(x: 200, y: 1000),
            windowFrame: secondary,
            screenFrame: secondary
        ),
        CGPoint(x: 200, y: 80),
        "pointer maps correctly on a secondary display"
    )

    // A display above the main one (positive Y in AppKit's global space).
    let above = CGRect(x: 0, y: 900, width: 1440, height: 900)
    checkEqual(
        PointerGeometry.screenLocalPoint(
            eventLocationInWindow: CGPoint(x: 100, y: 800),
            windowFrame: above,
            screenFrame: above
        ),
        CGPoint(x: 100, y: 100),
        "pointer maps correctly on a display above the main display"
    )
}

// MARK: - Clipboard image export

do {
    let image = makeTestImage(width: 40, height: 24)
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.shaobt.superfinder.tests.\(UUID().uuidString)"))
    check(ScreenshotPasteboard.copy(image: image, to: pasteboard), "composed image writes to pasteboard")
    if let png = pasteboard.data(forType: .png) {
        check(png.starts(with: [0x89, 0x50, 0x4E, 0x47]), "pasteboard contains PNG data")
    } else {
        check(false, "pasteboard PNG data")
    }
    check(pasteboard.data(forType: .tiff) != nil, "pasteboard contains TIFF data")
    pasteboard.clearContents()
}

// MARK: - Pin editing session

do {
    let source = makeTestImage(width: 200, height: 100)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 10, y: 20, width: 100, height: 50),
        image: source,
        workingScale: 2
    )
    let selection = CaptureSelection(rect: CGRect(x: 30, y: 10, width: 40, height: 20))
    let document = ScreenshotDocument(selection: selection, workingScale: 2, baseImage: captured.image)
    document.add(Annotation(
        kind: .rectangle(RectangleShape(center: CGPoint(x: 20, y: 10), size: CGSize(width: 10, height: 8), angle: 0, filled: false)),
        color: .annotationYellow,
        lineWidth: 3
    ))
    let session = PinEditingSession(capturedScreen: captured, document: document)
    check(session.capturedScreen === captured, "pin session keeps original full-display capture")
    check(session.document === document, "pin session keeps annotation document")
    checkEqual(session.screenFrame, captured.appKitFrame, "pin session keeps original screen frame")
    checkEqual(session.selection, document.selection, "pin session exposes current selection")

    var moved = document.selection
    moved.move(by: CGPoint(x: 5, y: 5), within: CGRect(origin: .zero, size: captured.screenPointSize))
    document.updateSelection(moved)
    checkEqual(session.selection.rect.origin, CGPoint(x: 35, y: 15), "pin session sees selection edits")
    checkEqual(session.document.annotations.count, 1, "pin session preserves annotations")

    let editable = document.copyForEditing()
    editable.moveAnnotation(id: document.annotations[0].id, by: CGPoint(x: 4, y: 4), commit: true)
    checkEqual(editable.annotations[0].center, CGPoint(x: 24, y: 14), "editing copy moves annotation")
    checkEqual(session.document.annotations[0].center, CGPoint(x: 20, y: 10), "pin document stays unchanged by editing copy")
    check(editable.canUndo, "editing copy keeps undo history")
}

// MARK: - Pin compositing into a new screenshot

do {
    let baseSource = makeTestImage(width: 100, height: 50)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 50),
        image: baseSource,
        workingScale: 1
    )
    let greenContext = CGContext(
        data: nil,
        width: 20,
        height: 10,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    greenContext.setFillColor(NSColor.green.cgColor)
    greenContext.fill(CGRect(x: 0, y: 0, width: 20, height: 10))
    let pinImage = greenContext.makeImage()!
    let composite = ScreenCompositor.compositing(
        captured,
        overlays: [ScreenOverlayImage(frame: CGRect(x: 10, y: 5, width: 20, height: 10), image: pinImage)]
    )
    check(composite != nil, "pin compositing produces a capture")
    if let composite, let pixel = sampledColor(composite.image!, x: 15, y: 8) {
        check(pixel.1 > 150 && pixel.0 < 100 && pixel.2 < 100, "pin is drawn at its screen position")
    } else {
        check(false, "pin compositing pixel sampling")
    }
    if let composite {
        if let top = sampledColor(composite.image!, x: 15, y: 20) {
            check(top.0 > 180 && top.2 < 100, "pin compositing preserves the base top orientation")
        }
        if let bottom = sampledColor(composite.image!, x: 15, y: 45) {
            check(bottom.2 > 180 && bottom.0 < 100, "pin compositing preserves the base bottom orientation")
        }
    }

    // The app's own pin list is authoritative. Only pins on the captured
    // screen are used, and their AppKit (bottom-left) frames are flipped into
    // the capture's top-left local space.
    let placements: [(frame: CGRect, image: CGImage)] = [
        (frame: CGRect(x: 10, y: 5, width: 20, height: 10), image: pinImage),
        (frame: CGRect(x: 200, y: 5, width: 20, height: 10), image: pinImage)
    ]
    let overlays = ScreenCompositor.pinOverlays(
        pins: placements,
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 50)
    )
    checkEqual(overlays.count, 1, "only pins on the captured screen are composited")
    checkEqual(
        overlays.first?.frame,
        CGRect(x: 10, y: 35, width: 20, height: 10),
        "a pin frame is flipped into top-left local coordinates"
    )

    let overlapping = ScreenCompositor.pinOverlays(
        pins: [
            (frame: CGRect(x: 0, y: 0, width: 40, height: 20), image: pinImage),
            (frame: CGRect(x: 10, y: 10, width: 40, height: 20), image: pinImage)
        ],
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 50)
    )
    checkEqual(overlapping.count, 2, "overlapping pins are all composited")
    checkEqual(
        overlapping.first?.frame,
        CGRect(x: 0, y: 30, width: 40, height: 20),
        "pins keep their compositing order"
    )
    check(
        ScreenCompositor.pinOverlays(
            pins: [(frame: CGRect(x: 0, y: 0, width: 0, height: 20), image: pinImage)],
            screenFrame: CGRect(x: 0, y: 0, width: 100, height: 50)
        ).isEmpty,
        "a zero-width pin is ignored"
    )
}

// MARK: - Native Retina composition

do {
    let source = makeTestImage(width: 200, height: 160)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
        image: source,
        workingScale: 2
    )
    checkEqual(captured.pixelWidth, 200, "native Retina capture keeps 2x width")
    checkEqual(captured.displayImage?.width, 200, "display image is not downscaled")
    let selection = CaptureSelection(rect: CGRect(x: 0, y: 0, width: 50, height: 40))
    let document = ScreenshotDocument(selection: selection, workingScale: 2,  baseImage: captured.image)
    let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured)
    checkEqual(composed?.width, 100, "native composition width uses backing scale")
    checkEqual(composed?.height, 80, "native composition height uses backing scale")
}

// MARK: - Screenshot composition

do {
    let source = makeTestImage(width: 200, height: 120)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 200, height: 120),
        image: source,
        workingScale: 1
    )
    let selection = CaptureSelection(rect: CGRect(x: 0, y: 0, width: 100, height: 50))
    let document = ScreenshotDocument(selection: selection, workingScale: 1,  baseImage: captured.image)
    let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured)
    check(composed != nil, "composition image exists")
    if let composed {
        checkEqual(composed.width, 100, "composition crop width")
        checkEqual(composed.height, 50, "composition crop height")
        if let color = sampledColor(composed, x: 10, y: 10) {
            check(color.0 > 200 && color.2 < 50, "composition preserves top red crop orientation")
        } else {
            check(false, "composition color sampling")
        }
    }
}

// MARK: - Filled rectangle composition

do {
    let source = makeTestImage(width: 200, height: 120)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 200, height: 120),
        image: source,
        workingScale: 1
    )
    let selection = CaptureSelection(rect: CGRect(x: 0, y: 0, width: 100, height: 50))
    let document = ScreenshotDocument(selection: selection, workingScale: 1, baseImage: captured.image)
    let filled = Annotation(
        kind: .rectangle(RectangleShape(
            center: CGPoint(x: 50, y: 25),
            size: CGSize(width: 40, height: 20),
            angle: 0,
            filled: true
        )),
        color: RGBAColor(0, 1, 0),
        lineWidth: 3
    )
    document.add(filled)
    if let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured),
       let color = sampledColor(composed, x: 50, y: 25) {
        check(color.1 > 200 && color.0 < 80 && color.2 < 80, "filled rectangle uses its outline color")
    } else {
        check(false, "filled rectangle composition")
    }

    document.setSelected(filled.id)
    document.updateSelected(filled: false)
    if let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured),
       let color = sampledColor(composed, x: 50, y: 25) {
        check(!(color.1 > 200 && color.0 < 80 && color.2 < 80), "non-filled rectangle leaves the center transparent")
    } else {
        check(false, "non-filled rectangle composition")
    }
}

// MARK: - Capture fidelity (never upsample)

do {
    // A 1x capture of a 2x display must stay at 1x pixels instead of being
    // stretched into a soft 2x bitmap; the working scale follows the pixels.
    let small = makeTestImage(width: 100, height: 80)
    let captured = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
        image: small,
        workingScale: 2
    )
    checkEqual(captured.pixelWidth, 100, "small capture keeps its native width")
    checkEqual(captured.pixelHeight, 80, "small capture keeps its native height")
    checkEqual(captured.workingScale, 1, "working scale follows the real capture pixels")

    // A capture larger than the requested working size is still downsampled to
    // the working size so crops and annotations share one coordinate system.
    let large = makeTestImage(width: 400, height: 320)
    let downsampled = try! CapturedScreen(
        screenFrame: CGRect(x: 0, y: 0, width: 100, height: 80),
        image: large,
        workingScale: 2
    )
    checkEqual(downsampled.pixelWidth, 200, "oversized capture is resampled to the working size")
    checkEqual(downsampled.pixelHeight, 160, "oversized capture keeps the working height")
    checkEqual(downsampled.workingScale, 2, "oversized capture keeps the requested scale")

    // A pin composed from a downscaled capture is still the size of the crop.
    let selection = CaptureSelection(rect: CGRect(x: 10, y: 10, width: 40, height: 30))
    let document = ScreenshotDocument(selection: selection, workingScale: captured.workingScale, baseImage: captured.image)
    if let composed = ScreenshotComposer.composeSelection(document: document, capturedScreen: captured) {
        checkEqual(composed.width, 40, "pin bitmap matches the selection width at 1x")
        checkEqual(composed.height, 30, "pin bitmap matches the selection height at 1x")
    } else {
        check(false, "pin composition from a native 1x capture")
    }
}

// MARK: - Pin sizing must stay pixel aligned

do {
    // A mouse-drawn selection is fractional, so the composed bitmap is
    // ceil(points * scale) and almost never an exact multiple of the backing
    // scale. Sizing the pin from the raw selection makes Core Animation
    // resample the whole bitmap (the "blurry, compressed pin" report).
    let bitmap = makeTestImage(width: 401, height: 241)
    let size = ScreenshotComposer.displayPointSize(image: bitmap, scale: 2)
    checkEqual(size, CGSize(width: 200.5, height: 120.5), "pin size is derived from the bitmap")
    checkEqual(size.width * 2, 401, "derived pin width is a whole device pixel count")
    checkEqual(size.height * 2, 241, "derived pin height is a whole device pixel count")
    check(size != CGSize(width: 200.3, height: 120.7), "raw fractional selection would resample")

    let oneToOne = ScreenshotComposer.displayPointSize(image: bitmap, scale: 1)
    checkEqual(oneToOne, CGSize(width: 401, height: 241), "1x displays keep one point per pixel")

    // Whole-point selections round-trip exactly.
    let even = makeTestImage(width: 400, height: 240)
    checkEqual(
        ScreenshotComposer.displayPointSize(image: even, scale: 2),
        CGSize(width: 200, height: 120),
        "whole-point selections keep their point size"
    )
}


do {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("com.shaobt.superfinder.livetext.tests"))
    check(ScreenshotPasteboard.copy(text: "你好 SuperFinder", to: pasteboard), "text is written to the pasteboard")
    checkEqual(pasteboard.string(forType: .string), "你好 SuperFinder", "pasteboard keeps the recognised text")
    check(!ScreenshotPasteboard.copy(text: "", to: pasteboard), "empty text is not copied")
}

// MARK: - Pinned text selection model

do {
    func makeLine(_ text: String, rect: CGRect, characterWidth: CGFloat) -> RecognizedTextLine {
        RecognizedTextLine(text: text, rect: rect) { index in
            guard index >= 0, index < text.count else { return nil }
            return CGRect(
                x: rect.minX + CGFloat(index) * characterWidth,
                y: rect.minY,
                width: characterWidth,
                height: rect.height
            )
        }
    }

    let model = TextSelectionModel(lines: [
        makeLine("abc", rect: CGRect(x: 10, y: 50, width: 30, height: 10), characterWidth: 10),
        makeLine("def", rect: CGRect(x: 10, y: 20, width: 30, height: 10), characterWidth: 10)
    ])

    checkEqual(model.transcript, "abc\ndef", "transcript joins lines with newlines")
    checkEqual(model.lineIndex(at: CGPoint(x: 15, y: 55)), 0, "point on the first line hits it")
    checkEqual(model.lineIndex(at: CGPoint(x: 15, y: 25)), 1, "point on the second line hits it")
    checkEqual(model.lineIndex(at: CGPoint(x: 15, y: 63)), 0, "hovering just above a line still counts")
    checkEqual(model.lineIndex(at: CGPoint(x: 200, y: 200)), nil, "empty area is not text")

    checkEqual(model.characterIndex(inLine: 0, at: CGPoint(x: 12, y: 55)), 0, "line start maps to the first character")
    checkEqual(model.characterIndex(inLine: 0, at: CGPoint(x: 22, y: 55)), 1, "mid-line maps to the second character")
    checkEqual(model.characterIndex(inLine: 0, at: CGPoint(x: 45, y: 55)), 3, "past the end maps to the line end")

    let range = model.makeRange(anchor: (line: 1, character: 2), focus: (line: 0, character: 1))
    checkEqual(range.startLine, 0, "dragging upwards normalises the selection start")
    checkEqual(range.startCharacter, 1, "selection start character is normalised")
    checkEqual(range.endLine, 1, "selection end line is normalised")
    checkEqual(range.endCharacter, 2, "selection end character is normalised")

    let rects = model.selectionRects(range)
    checkEqual(rects.count, 2, "a two-line selection produces one rect per line")
    checkEqual(rects.first, CGRect(x: 20, y: 50, width: 20, height: 10), "first rect covers the selected characters")
    checkEqual(rects.last, CGRect(x: 10, y: 20, width: 20, height: 10), "second rect covers the selected characters")
    checkEqual(model.text(in: range), "bc\nde", "selection text matches the highlighted characters")

    checkEqual(model.clampedLineIndex(at: CGPoint(x: 0, y: 900)), 0, "dragging above the text clamps to the first line")
    checkEqual(model.clampedLineIndex(at: CGPoint(x: 0, y: -900)), 1, "dragging below the text clamps to the last line")
}

do {
    // A character box that does not belong to its line used to stretch the
    // highlight to the top-left corner of the pin.
    let lineRect = CGRect(x: 10, y: 50, width: 60, height: 10)
    let line = RecognizedTextLine(text: "abcdef", rect: lineRect) { index in
        if index == 3 { return CGRect(x: 0, y: 0, width: 900, height: 600) }
        return CGRect(x: 10 + CGFloat(index) * 10, y: 50, width: 10, height: 10)
    }
    let model = TextSelectionModel(lines: [line])
    let range = TextSelectionRange(startLine: 0, startCharacter: 0, endLine: 0, endCharacter: 6)
    let rects = model.selectionRects(range)
    checkEqual(rects.count, 1, "one line produces one highlight rect")
    if let rect = rects.first {
        check(rect.width <= lineRect.width + 4, "a rogue character box does not stretch the highlight")
        check(rect.minX >= lineRect.minX - 2, "the highlight never starts left of the line")
        check(rect.minY >= lineRect.minY - 2 && rect.maxY <= lineRect.maxY + 2, "the highlight stays on its line")
    }
    let rogue = model.characterRect(inLine: 0, at: 3)
    check(rogue.width <= lineRect.width / 3 + 2, "a rogue box falls back to a proportional slice")
}

// MARK: - Pinned text menu

do {
    checkEqual(LiveTextPolicy.pinEscapeAction(hasSelection: true), .clearSelection, "Esc clears a text selection first")
    checkEqual(LiveTextPolicy.pinEscapeAction(hasSelection: false), .closePin, "Esc closes the pin when nothing is selected")

    let withSelection = LiveTextPolicy.pinMenuState(hasSelection: true)
    check(withSelection.copySelectionEnabled, "copy-selection is enabled with a selection")
    check(withSelection.copyAllEnabled && withSelection.panelEnabled, "copy-all and the panel stay available")

    let withoutSelection = LiveTextPolicy.pinMenuState(hasSelection: false)
    check(!withoutSelection.copySelectionEnabled, "copy-selection is disabled without a selection")
    check(withoutSelection.copyAllEnabled && withoutSelection.panelEnabled, "copy-all and the panel stay enabled")

    // ⌘C follows the selection instead of always copying the bitmap.
    checkEqual(LiveTextPolicy.pinCopyTarget(hasSelection: true), .selectedText, "⌘C copies selected text when there is a selection")
    checkEqual(LiveTextPolicy.pinCopyTarget(hasSelection: false), .image, "⌘C copies the pinned image when nothing is selected")
}

// MARK: - Pin zoom

do {
    checkEqual(PinZoom.normalized(2), 2, "zoom keeps an in-range value")
    checkEqual(PinZoom.normalized(0.01), PinZoom.minimum, "zoom clamps at the low end")
    checkEqual(PinZoom.normalized(9), PinZoom.maximum, "zoom clamps at the high end")
    checkEqual(PinZoom.normalized(1.01), 1, "zoom just above actual size snaps to 1")
    checkEqual(PinZoom.normalized(0.98), 1, "zoom just below actual size snaps to 1")
    checkEqual(PinZoom.normalized(1.05), 1.05, "zoom outside the snap band is kept")

    check(PinZoom.factor(scrollingDeltaY: 1, precise: false) > 1, "a wheel notch up zooms in")
    check(PinZoom.factor(scrollingDeltaY: -1, precise: false) < 1, "a wheel notch down zooms out")
    checkEqual(PinZoom.factor(scrollingDeltaY: 0, precise: false), 1, "an empty wheel delta does nothing")
    let preciseUp = PinZoom.factor(scrollingDeltaY: 40, precise: true)
    let preciseDown = PinZoom.factor(scrollingDeltaY: -40, precise: true)
    check(abs(preciseUp * preciseDown - 1) < 1e-9, "precise scroll deltas are symmetric")

    // Zooming around the pointer must keep the point under it on screen.
    let anchored = PinZoom.anchoredOrigin(
        oldOrigin: CGPoint(x: 200, y: 200),
        oldSize: CGSize(width: 100, height: 60),
        newSize: CGSize(width: 200, height: 120),
        anchor: CGPoint(x: 25, y: 30)
    )
    checkEqual(anchored, CGPoint(x: 175, y: 170), "the zoom anchor keeps its fraction of the window")
    checkEqual(anchored.x + 50, 225, "the anchor keeps its screen x")
    checkEqual(anchored.y + 60, 230, "the anchor keeps its screen y")

    let clamped = PinZoom.clampedOrigin(
        CGPoint(x: -5000, y: -5000),
        size: CGSize(width: 100, height: 60),
        visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 900)
    )
    checkEqual(clamped, CGPoint(x: -52, y: -12), "a zoomed pin keeps 48 points on screen")
}

// MARK: - Scroll direction

do {
    let suiteName = "com.shaobt.superfinder.tests.scroll-\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else {
        fatalError("cannot create a test defaults suite")
    }
    defer { defaults.removePersistentDomain(forName: suiteName) }

    let fresh = ScrollDirectionConfiguration(defaults: defaults)
    check(fresh.isEnabled, "scroll direction is enabled by default")
    checkEqual(fresh.mouseMode, .classic, "the mouse defaults to the Windows direction")
    checkEqual(fresh.trackpadMode, .natural, "the trackpad defaults to the natural direction")

    let custom = ScrollDirectionConfiguration(
        isEnabled: false,
        mouseMode: .natural,
        trackpadMode: .classic
    )
    custom.persist(to: defaults)
    checkEqual(
        ScrollDirectionConfiguration(defaults: defaults),
        custom,
        "the configuration round trips through UserDefaults"
    )

    // A corrupted value must never disable the feature or move the defaults.
    defaults.set("bogus", forKey: ScrollDirectionConfiguration.mouseKey)
    defaults.set("bogus", forKey: ScrollDirectionConfiguration.trackpadKey)
    let recovered = ScrollDirectionConfiguration(defaults: defaults)
    check(!recovered.isEnabled, "a stored disabled flag survives a corrupt mode")
    checkEqual(recovered.mouseMode, .classic, "an unknown mouse mode falls back to classic")
    checkEqual(recovered.trackpadMode, .natural, "an unknown trackpad mode falls back to natural")
    defaults.removePersistentDomain(forName: suiteName)

    checkEqual(ScrollDevice.device(isContinuous: true), .trackpad, "continuous deltas belong to the trackpad")
    checkEqual(ScrollDevice.device(isContinuous: false), .mouse, "line deltas belong to the wheel mouse")

    // systemInverted is NSEvent.isDirectionInvertedFromDevice: true when macOS
    // already applied natural scrolling. Classic and natural are absolute.
    check(
        !ScrollDirectionPolicy.needsInversion(mode: .system, systemInverted: true),
        "system mode never touches a natural event"
    )
    check(
        !ScrollDirectionPolicy.needsInversion(mode: .system, systemInverted: false),
        "system mode never touches a classic event"
    )
    check(
        ScrollDirectionPolicy.needsInversion(mode: .classic, systemInverted: true),
        "classic mode undoes natural scrolling"
    )
    check(
        !ScrollDirectionPolicy.needsInversion(mode: .classic, systemInverted: false),
        "classic mode leaves an already classic event alone"
    )
    check(
        !ScrollDirectionPolicy.needsInversion(mode: .natural, systemInverted: true),
        "natural mode leaves a natural event alone"
    )
    check(
        ScrollDirectionPolicy.needsInversion(mode: .natural, systemInverted: false),
        "natural mode undoes classic scrolling"
    )

    let windowsSetup = ScrollDirectionConfiguration(
        isEnabled: true,
        mouseMode: .classic,
        trackpadMode: .natural
    )
    check(
        ScrollDirectionPolicy.needsInversion(
            configuration: windowsSetup,
            device: .mouse,
            systemInverted: true
        ),
        "the Windows mouse setup flips a natural wheel event"
    )
    check(
        !ScrollDirectionPolicy.needsInversion(
            configuration: windowsSetup,
            device: .trackpad,
            systemInverted: true
        ),
        "the natural trackpad setup leaves a natural gesture alone"
    )
    check(
        !ScrollDirectionPolicy.needsInversion(
            configuration: ScrollDirectionConfiguration(
                isEnabled: false,
                mouseMode: .classic,
                trackpadMode: .classic
            ),
            device: .mouse,
            systemInverted: true
        ),
        "a disabled configuration never inverts"
    )
    check(
        windowsSetup.setting(.classic, for: .trackpad).trackpadMode == .classic,
        "setting one device leaves the other alone"
    )
    checkEqual(
        ScrollDirectionPolicy.physicalDelta(3, wasInverted: true),
        -3,
        "the pin recovers the physical delta after a flip"
    )
    checkEqual(
        ScrollDirectionPolicy.physicalDelta(3, wasInverted: false),
        3,
        "an unflipped delta stays as delivered"
    )

    // Event transformation. Setting the line delta makes macOS recompute the
    // point/fixed fields, so the inverter must read everything first and write
    // the point delta last.
    guard let event = CGEvent(
        scrollWheelEvent2Source: nil,
        units: .pixel,
        wheelCount: 2,
        wheel1: 12,
        wheel2: 5,
        wheel3: 0
    ) else {
        fatalError("cannot create a synthetic scroll event")
    }
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis1, value: 12.5)
    event.setDoubleValueField(.scrollWheelEventFixedPtDeltaAxis2, value: 5.5)
    let before = ScrollEventInverter.deltas(of: event)
    check(before.pointY > 0, "the synthetic event carries a vertical pixel delta")
    check(before.pointX > 0, "the synthetic event carries a horizontal pixel delta")

    ScrollEventInverter.invert(event)
    let after = ScrollEventInverter.deltas(of: event)
    checkEqual(after.lineY, -before.lineY, "inversion flips the vertical line delta")
    checkEqual(after.lineX, -before.lineX, "inversion flips the horizontal line delta")
    checkEqual(after.pointY, -before.pointY, "inversion flips the vertical pixel delta")
    checkEqual(after.pointX, -before.pointX, "inversion flips the horizontal pixel delta")
    checkEqual(after.fixedY, -before.fixedY, "inversion flips the vertical fixed delta")
    checkEqual(after.fixedX, -before.fixedX, "inversion flips the horizontal fixed delta")
    checkEqual(
        event.getIntegerValueField(.scrollWheelEventIsContinuous),
        1,
        "inversion keeps the event continuous"
    )

    ScrollEventInverter.invert(event)
    checkEqual(
        ScrollEventInverter.deltas(of: event),
        before,
        "a second inversion restores every delta exactly"
    )

    // The tap records the events it inverted; the pin consumes its own event.
    ScrollFlipJournal.shared.reset()
    let stamp: UInt64 = 123_456_789
    ScrollFlipJournal.shared.record(timestamp: stamp)
    check(ScrollFlipJournal.shared.consume(timestamp: stamp), "a recorded flip is consumed")
    check(!ScrollFlipJournal.shared.consume(timestamp: stamp), "a flip is consumed only once")
    check(!ScrollFlipJournal.shared.consume(timestamp: 0), "a zero timestamp never matches")

    for index in 1...100 {
        ScrollFlipJournal.shared.record(timestamp: UInt64(index))
    }
    check(ScrollFlipJournal.shared.count <= 64, "the flip journal is bounded")
    check(!ScrollFlipJournal.shared.consume(timestamp: 1), "the journal drops its oldest entry")
    check(ScrollFlipJournal.shared.consume(timestamp: 100), "the newest flip is still recorded")

    checkEqual(
        ScrollDirectionMode.classic.detail(for: .mouse),
        "滚轮向下 = 页面向下",
        "the mouse detail names the wheel direction"
    )
    checkEqual(
        ScrollDirectionMode.natural.detail(for: .trackpad),
        "双指上滑 = 页面向下（内容跟手）",
        "the trackpad detail names the finger direction"
    )
    checkEqual(ScrollDirectionStatus.active.displayName, "已生效（全系统）", "active status text")
    check(
        ScrollDirectionStatus.permissionMissing.needsPermission,
        "a missing permission is actionable"
    )
    check(
        ScrollDirectionStatus.failed("x").isFailure,
        "a failure is reported as a failure"
    )
}

// MARK: - Summary

try? fileManager.removeItem(at: root)

print("")
print("Tests: \(checkCount) checks, \(failureCount) failure(s)")
if failureCount > 0 {
    exit(1)
}
print("ALL TESTS PASSED")
