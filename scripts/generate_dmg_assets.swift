#!/usr/bin/env swift
import AppKit
import Darwin
import Foundation

// MARK: - Constants & Layout Spec (600 x 400 pt inner Finder canvas)

private let canvasWidth: CGFloat = 600
private let canvasHeight: CGFloat = 400
private let finderTitleBarHeight: Int = 28

// Finder Icon View coordinates (origin at top-left of inner content area)
private let appIconCenter = (x: UInt32(172), y: UInt32(152))
private let applicationsCenter = (x: UInt32(428), y: UInt32(152))
// Park hidden dot-entries well below the 400pt canvas so even if a user enables `Cmd+Shift+.`
// (Show Hidden Files) in Finder, they never overlap the lower Gatekeeper guidance card.
private let hiddenMetadataY = UInt32(580)

// MARK: - CLI Dispatch

private func printUsageAndExit() -> Never {
    fputs(
        """
        Usage:
          swift scripts/generate_dmg_assets.swift render-background <out-1x.png> <out-2x.png>
          swift scripts/generate_dmg_assets.swift write-dsstore <mounted-volume-dir> <volume-name>
        \n
        """,
        stderr
    )
    exit(1)
}

guard CommandLine.arguments.count >= 2 else {
    printUsageAndExit()
}

switch CommandLine.arguments[1] {
case "render-background":
    guard CommandLine.arguments.count == 4 else { printUsageAndExit() }
    try renderBackgroundPNG(scale: 1, outputPath: CommandLine.arguments[2])
    try renderBackgroundPNG(scale: 2, outputPath: CommandLine.arguments[3])

case "write-dsstore":
    guard CommandLine.arguments.count == 4 else { printUsageAndExit() }
    try writeVolumeDSStore(mountPath: CommandLine.arguments[2], volumeName: CommandLine.arguments[3])

default:
    printUsageAndExit()
}

// MARK: - 1. Retina DMG Background Renderer (Magpie Light Palette)

private func srgb(_ hex: UInt32, alpha: CGFloat = 1.0) -> NSColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

private func pingFangFont(size: CGFloat, weight: NSFont.Weight) -> NSFont {
    let descriptorName: String = {
        switch weight {
        case .semibold, .bold: return "PingFangSC-Semibold"
        case .medium: return "PingFangSC-Medium"
        default: return "PingFangSC-Regular"
        }
    }()
    return NSFont(name: descriptorName, size: size) ?? NSFont.systemFont(ofSize: size, weight: weight)
}

/// Converts top-down rect `(x, topY, w, h)` on `600x400` canvas into AppKit bottom-up coordinates.
private func canvasRect(x: CGFloat, topY: CGFloat, width: CGFloat, height: CGFloat) -> NSRect {
    NSRect(x: x, y: canvasHeight - topY - height, width: width, height: height)
}

private func renderBackgroundPNG(scale: Int, outputPath: String) throws {
    let pixelW = Int(canvasWidth) * scale
    let pixelH = Int(canvasHeight) * scale

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "DMGAssets", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }
    // Setting logical point size encodes 72 DPI for 1x and 144 DPI for 2x,
    // which `tiffutil -cathidpicheck` combines into a native HiDPI multi-representation TIFF.
    rep.size = NSSize(width: canvasWidth, height: canvasHeight)

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        NSGraphicsContext.restoreGraphicsState()
        throw NSError(domain: "DMGAssets", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }
    NSGraphicsContext.current = ctx
    ctx.shouldAntialias = true
    ctx.imageInterpolation = .high
    let cg = ctx.cgContext

    // 1. Magpie Light Canvas (#F4F5F7) — guarantees crisp dark Finder icon labels in both Light & Dark macOS modes
    let bgColor = srgb(0xF4F5F7)
    let cardColor = srgb(0xFFFFFF)
    let borderColor = srgb(0xE5E7EB)
    let textPrimary = srgb(0x111827)
    let textMuted = srgb(0x6B7280)
    let textSecondary = srgb(0x4B5563)
    let accentIndigo = srgb(0x4F46E5)
    let accentSoft = srgb(0xEEF2FF)

    bgColor.setFill()
    NSRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight).fill()

    // 2. Top Instruction Caption
    let topCaption = NSAttributedString(
        string: "将左侧 MiFiBar 拖入右侧 Applications 文件夹即可完成安装",
        attributes: [
            .font: pingFangFont(size: 13.5, weight: .medium),
            .foregroundColor: textMuted,
            .kern: 0.15,
        ]
    )
    let topSize = topCaption.size()
    let topOrigin = NSPoint(
        x: (canvasWidth - topSize.width) / 2.0,
        y: canvasHeight - 36.0 - topSize.height
    )
    topCaption.draw(at: topOrigin)

    // 3. Center Directional Pill & Compact Geometric Arrow (between x=172 and x=428 at topY=152)
    let arrowCenterX: CGFloat = 300.0
    let arrowCenterY: CGFloat = canvasHeight - CGFloat(appIconCenter.y)

    let pillW: CGFloat = 48.0
    let pillH: CGFloat = 28.0
    let pillRect = NSRect(
        x: arrowCenterX - pillW / 2.0,
        y: arrowCenterY - pillH / 2.0,
        width: pillW,
        height: pillH
    )
    let pillPath = NSBezierPath(roundedRect: pillRect, xRadius: pillH / 2.0, yRadius: pillH / 2.0)
    cardColor.setFill()
    pillPath.fill()
    let pillBorder = NSBezierPath(
        roundedRect: pillRect.insetBy(dx: 0.5, dy: 0.5),
        xRadius: (pillH - 1.0) / 2.0,
        yRadius: (pillH - 1.0) / 2.0
    )
    pillBorder.lineWidth = 1.0
    borderColor.setStroke()
    pillBorder.stroke()

    // Crisp compact arrow inside pill (shaft 15pt, chevron 5pt)
    cg.saveGState()
    accentIndigo.setStroke()
    let shaft = NSBezierPath()
    shaft.lineWidth = 1.85
    shaft.lineCapStyle = .round
    shaft.lineJoinStyle = .round
    shaft.move(to: NSPoint(x: arrowCenterX - 7.5, y: arrowCenterY))
    shaft.line(to: NSPoint(x: arrowCenterX + 7.5, y: arrowCenterY))
    shaft.stroke()

    let chevron = NSBezierPath()
    chevron.lineWidth = 1.85
    chevron.lineCapStyle = .round
    chevron.lineJoinStyle = .round
    chevron.move(to: NSPoint(x: arrowCenterX + 2.5, y: arrowCenterY + 5.0))
    chevron.line(to: NSPoint(x: arrowCenterX + 8.0, y: arrowCenterY))
    chevron.line(to: NSPoint(x: arrowCenterX + 2.5, y: arrowCenterY - 5.0))
    chevron.stroke()
    cg.restoreGState()

    // 4. Lower Gatekeeper Guidance Card (Magpie Card style: #FFFFFF fill, 1pt #E5E7EB border, 12pt radius)
    let cardMarginX: CGFloat = 32.0
    let cardTopY: CGFloat = 286.0
    let cardHeight: CGFloat = 82.0
    let cardRect = canvasRect(
        x: cardMarginX,
        topY: cardTopY,
        width: canvasWidth - cardMarginX * 2.0,
        height: cardHeight
    )
    let cardRadius: CGFloat = 12.0
    let cardFillPath = NSBezierPath(roundedRect: cardRect, xRadius: cardRadius, yRadius: cardRadius)
    cardColor.setFill()
    cardFillPath.fill()

    let cardStrokePath = NSBezierPath(
        roundedRect: cardRect.insetBy(dx: 0.5, dy: 0.5),
        xRadius: cardRadius - 0.5,
        yRadius: cardRadius - 0.5
    )
    cardStrokePath.lineWidth = 1.0
    borderColor.setStroke()
    cardStrokePath.stroke()

    // Card inner layout: Row 1 (Badge + Semibold Heading), Row 2 (Single-line Step Guide)
    let innerLeft = cardMarginX + 18.0
    let row1TopY = cardTopY + 15.0

    // Soft Indigo Shield Badge (22 x 22 pt)
    let badgeSize: CGFloat = 22.0
    let badgeRect = canvasRect(x: innerLeft, topY: row1TopY - 1.5, width: badgeSize, height: badgeSize)
    let badgePath = NSBezierPath(roundedRect: badgeRect, xRadius: 6.0, yRadius: 6.0)
    accentSoft.setFill()
    badgePath.fill()

    if let symbol = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: nil) {
        let symConfig = NSImage.SymbolConfiguration(pointSize: 12.0, weight: .semibold)
            .applying(.init(paletteColors: [.white, accentIndigo]))
        if let tinted = symbol.withSymbolConfiguration(symConfig) {
            let symSize = tinted.size
            let symRect = NSRect(
                x: badgeRect.midX - symSize.width / 2.0,
                y: badgeRect.midY - symSize.height / 2.0,
                width: symSize.width,
                height: symSize.height
            )
            tinted.draw(in: symRect)
        }
    }

    let headingAttr = NSAttributedString(
        string: "首次打开若被系统拦截",
        attributes: [
            .font: pingFangFont(size: 13.0, weight: .semibold),
            .foregroundColor: textPrimary,
            .kern: 0.1,
        ]
    )
    let headingSize = headingAttr.size()
    headingAttr.draw(
        at: NSPoint(
            x: innerLeft + badgeSize + 8.0,
            y: badgeRect.midY - headingSize.height / 2.0
        )
    )

    // Row 2: Concise single-line instruction with key macOS UI labels emphasized & optical CJK bracket kerning
    let bodyFontRegular = pingFangFont(size: 12.0, weight: .regular)
    let bodyFontMedium = pingFangFont(size: 12.0, weight: .semibold)
    let bodyText = NSMutableAttributedString()
    let segments: [(String, Bool)] = [
        ("请先在弹窗点击", false),
        ("「完成」", true),
        ("，再前往", false),
        ("「系统设置 > 隐私与安全性」", true),
        ("滑到底部点击", false),
        ("「仍要打开」", true),
    ]
    for (str, emphasized) in segments {
        bodyText.append(
            NSAttributedString(
                string: str,
                attributes: [
                    .font: emphasized ? bodyFontMedium : bodyFontRegular,
                    .foregroundColor: emphasized ? textPrimary : textSecondary,
                    .kern: 0.05,
                ]
            )
        )
    }
    // Tighten built-in half-em outer advance on corner brackets `「` / `」` for natural Chinese reading rhythm
    let fullStr = bodyText.string as NSString
    for idx in 0..<fullStr.length {
        let ch = fullStr.character(at: idx)
        if ch == 0x300C, idx > 0 { // char immediately before `「`
            let prev = fullStr.character(at: idx - 1)
            if prev != 0xFF0C { // keep normal comma spacing after `，`
                bodyText.addAttribute(.kern, value: -3.0, range: NSRange(location: idx - 1, length: 1))
            }
        } else if ch == 0x300D, idx + 1 < fullStr.length { // `」` before non-comma CJK char
            let next = fullStr.character(at: idx + 1)
            if next != 0xFF0C {
                bodyText.addAttribute(.kern, value: -3.0, range: NSRange(location: idx, length: 1))
            } else {
                bodyText.addAttribute(.kern, value: -4.0, range: NSRange(location: idx, length: 1))
            }
        }
    }

    let bodySize = bodyText.size()
    let maxBodyWidth = cardRect.width - 36.0
    if bodySize.width > maxBodyWidth {
        throw NSError(
            domain: "DMGAssets",
            code: 3,
            userInfo: [NSLocalizedDescriptionKey: "Gatekeeper guide line (\(bodySize.width) pt) exceeds card width (\(maxBodyWidth) pt)"]
        )
    }

    let row2TopY = cardTopY + 46.0
    bodyText.draw(
        at: NSPoint(
            x: innerLeft,
            y: canvasHeight - row2TopY - bodySize.height
        )
    )

    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DMGAssets", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    let outURL = URL(fileURLWithPath: outputPath)
    try FileManager.default.createDirectory(
        at: outURL.deletingLastPathComponent(),
        withIntermediateDirectories: true
    )
    try pngData.write(to: outURL)
}

// MARK: - 2. Pure-Swift Finder .DS_Store + Carbon Alias Generator (Headless CI Safe)

private struct BigEndianWriter {
    private(set) var data = Data()

    mutating func writeUInt8(_ v: UInt8) {
        data.append(v)
    }

    mutating func writeUInt16(_ v: UInt16) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    mutating func writeInt16(_ v: Int16) {
        writeUInt16(UInt16(bitPattern: v))
    }

    mutating func writeUInt32(_ v: UInt32) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
    }

    mutating func writeASCII(_ s: String, fixedLength: Int? = nil) {
        let bytes = Array(s.utf8)
        if let fixedLength {
            let clipped = Array(bytes.prefix(fixedLength))
            data.append(contentsOf: clipped)
            if clipped.count < fixedLength {
                data.append(Data(repeating: 0, count: fixedLength - clipped.count))
            }
        } else {
            data.append(contentsOf: bytes)
        }
    }

    mutating func writePascalString(_ s: String, paddedTo totalBytes: Int) {
        let utf8 = Array(s.utf8.prefix(totalBytes - 1))
        data.append(UInt8(utf8.count))
        data.append(contentsOf: utf8)
        let rem = totalBytes - 1 - utf8.count
        if rem > 0 {
            data.append(Data(repeating: 0, count: rem))
        }
    }

    mutating func writeUTF16BE(_ s: String) {
        for unit in s.utf16 {
            writeUInt16(unit)
        }
    }

    mutating func writeBytes(_ bytes: Data) {
        data.append(bytes)
    }
}

private func statInodeAndBirthtime(path: String) throws -> (ino: UInt32, macEpochSeconds: UInt32) {
    var st = Darwin.stat()
    guard Darwin.lstat(path, &st) == 0 else {
        throw NSError(domain: "DMGAssets", code: 10, userInfo: [NSLocalizedDescriptionKey: "lstat failed for \(path)"])
    }
    // Classic Mac epoch is 1904-01-01 00:00:00 UTC (2,082,844,800 seconds before Unix 1970-01-01)
    let unixSec = Int64(st.st_birthtimespec.tv_sec > 0 ? st.st_birthtimespec.tv_sec : st.st_mtimespec.tv_sec)
    let macSec = UInt32(clamping: max(0, unixSec + 2_082_844_800))
    return (UInt32(truncatingIfNeeded: st.st_ino), macSec)
}

/// Builds a clean Carbon Alias v2 record (`alis`) referencing `/.background/background.tiff` on `<volumeName>`
/// without leaking any local host filesystem paths (omits tag 0x0014).
private func makeBackgroundCarbonAlias(
    volumeName: String,
    volumeCreatedMac: UInt32,
    parentDirName: String,
    parentDirCNID: UInt32,
    fileName: String,
    fileCNID: UInt32,
    fileCreatedMac: UInt32
) -> Data {
    var body = BigEndianWriter()
    body.writeUInt16(2)                                  // Version = 2
    body.writeUInt16(0)                                  // Kind = 0 (file)
    body.writePascalString(volumeName, paddedTo: 28)     // Volume name (1 + 27)
    body.writeUInt32(volumeCreatedMac)                   // Volume creation date (Mac epoch)
    body.writeASCII("H+", fixedLength: 2)                // HFS+ signature
    body.writeUInt16(5)                                  // Disk type = 5 (ejectable disk image)
    body.writeUInt32(parentDirCNID)                      // Parent directory CNID
    body.writePascalString(fileName, paddedTo: 64)       // File name (1 + 63)
    body.writeUInt32(fileCNID)                           // Target file CNID
    body.writeUInt32(fileCreatedMac)                     // File creation date (Mac epoch)
    body.writeUInt32(0)                                  // Creator code
    body.writeUInt32(0)                                  // Type code
    body.writeInt16(-1)                                  // nlvlFrom
    body.writeInt16(-1)                                  // nlvlTo
    body.writeUInt32(0x0000_0D02)                        // Volume attributes
    body.writeUInt16(0)                                  // Volume FS ID
    body.writeBytes(Data(repeating: 0, count: 10))       // Reserved (10 bytes -> 150-byte fixed header with 6-byte prefix)

    func appendExtra(tag: Int16, payload: Data) {
        body.writeInt16(tag)
        body.writeUInt16(UInt16(payload.count))
        body.writeBytes(payload)
        if payload.count % 2 != 0 {
            body.writeUInt8(0)
        }
    }

    // Tag 0: Parent directory name
    appendExtra(tag: 0, payload: Data(parentDirName.utf8))

    // Tag 1: Parent directory CNID
    var parentIDBuf = BigEndianWriter()
    parentIDBuf.writeUInt32(parentDirCNID)
    appendExtra(tag: 1, payload: parentIDBuf.data)

    // Tag 2: Carbon HFS path ("<Vol>:.background:background.tiff")
    let carbonPath = "\(volumeName):\(parentDirName):\(fileName)"
    appendExtra(tag: 2, payload: Data(carbonPath.utf8))

    // Tag 14: Unicode filename (uint16 char count + UTF-16BE)
    var fnUni = BigEndianWriter()
    fnUni.writeUInt16(UInt16(fileName.utf16.count))
    fnUni.writeUTF16BE(fileName)
    appendExtra(tag: 14, payload: fnUni.data)

    // Tag 15: Unicode volume name (uint16 char count + UTF-16BE)
    var volUni = BigEndianWriter()
    volUni.writeUInt16(UInt16(volumeName.utf16.count))
    volUni.writeUTF16BE(volumeName)
    appendExtra(tag: 15, payload: volUni.data)

    // Tag 18: Volume-relative POSIX path ("/.background/background.tiff")
    let posixPath = "/\(parentDirName)/\(fileName)"
    appendExtra(tag: 18, payload: Data(posixPath.utf8))

    // Tag 19: Volume mount point ("/Volumes/<volumeName>")
    let mountPoint = "/Volumes/\(volumeName)"
    appendExtra(tag: 19, payload: Data(mountPoint.utf8))

    // Tag -1: End of alias record
    body.writeInt16(-1)
    body.writeUInt16(0)

    let totalLen = UInt16(6 + body.data.count)
    var record = BigEndianWriter()
    record.writeUInt32(0)          // User type = 0
    record.writeUInt16(totalLen)   // Total alias length
    record.writeBytes(body.data)
    return record.data
}

private enum DSStoreValue {
    case blob(Data)
    case long(UInt32)
}

private struct DSStoreRecord {
    let filename: String
    let code: String
    let value: DSStoreValue

    func encoded() -> Data {
        var w = BigEndianWriter()
        w.writeUInt32(UInt32(filename.utf16.count))
        w.writeUTF16BE(filename)
        w.writeASCII(code, fixedLength: 4)
        switch value {
        case .blob(let d):
            w.writeASCII("blob", fixedLength: 4)
            w.writeUInt32(UInt32(d.count))
            w.writeBytes(d)
        case .long(let v):
            w.writeASCII("long", fixedLength: 4)
            w.writeUInt32(v)
        }
        return w.data
    }
}

private func makeIlocBlob(x: UInt32, y: UInt32) -> Data {
    var w = BigEndianWriter()
    w.writeUInt32(x)
    w.writeUInt32(y)
    w.writeUInt32(0xFFFF_FFFF)
    w.writeUInt32(0xFFFF_0000)
    return w.data
}

private func writeVolumeDSStore(mountPath: String, volumeName: String) throws {
    let bgDirPath = (mountPath as NSString).appendingPathComponent(".background")
    let bgFilePath = (bgDirPath as NSString).appendingPathComponent("background.tiff")

    let volStat = try statInodeAndBirthtime(path: mountPath)
    let bgDirStat = try statInodeAndBirthtime(path: bgDirPath)
    let bgFileStat = try statInodeAndBirthtime(path: bgFilePath)

    let aliasData = makeBackgroundCarbonAlias(
        volumeName: volumeName,
        volumeCreatedMac: volStat.macEpochSeconds,
        parentDirName: ".background",
        parentDirCNID: bgDirStat.ino,
        fileName: "background.tiff",
        fileCNID: bgFileStat.ino,
        fileCreatedMac: bgFileStat.macEpochSeconds
    )

    let outerWidth = Int(canvasWidth)
    let outerHeight = Int(canvasHeight) + finderTitleBarHeight
    let bwspDict: [String: Any] = [
        "ContainerShowSidebar": false,
        "ShowPathbar": false,
        "ShowSidebar": false,
        "ShowStatusBar": false,
        "ShowTabView": false,
        "ShowToolbar": false,
        "WindowBounds": "{{220, 220}, {\(outerWidth), \(outerHeight)}}",
    ]
    let bwspData = try PropertyListSerialization.data(fromPropertyList: bwspDict, format: .binary, options: 0)

    let icvpDict: [String: Any] = [
        "arrangeBy": "none",
        "backgroundColorBlue": 0.969,
        "backgroundColorGreen": 0.961,
        "backgroundColorRed": 0.957,
        "backgroundImageAlias": aliasData,
        "backgroundType": 2,
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "iconSize": 104.0,
        "labelOnBottom": true,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
        "showIconPreview": true,
        "showItemInfo": false,
        "textSize": 13.0,
        "viewOptionsVersion": 1,
    ]
    let icvpData = try PropertyListSerialization.data(fromPropertyList: icvpDict, format: .binary, options: 0)

    // macOS Sonoma/Sequoia Finder resolves custom DMG backgrounds primarily via `.pBBk` (URL bookmark data)
    let bgFileURL = URL(fileURLWithPath: bgFilePath)
    let bookmarkData = try bgFileURL.bookmarkData(
        options: [],
        includingResourceValuesForKeys: nil,
        relativeTo: nil
    )

    var records: [DSStoreRecord] = [
        DSStoreRecord(filename: ".", code: "bwsp", value: .blob(bwspData)),
        DSStoreRecord(filename: ".", code: "icvp", value: .blob(icvpData)),
        DSStoreRecord(filename: ".", code: "pBBk", value: .blob(bookmarkData)),
        DSStoreRecord(filename: ".", code: "vSrn", value: .long(1)),
        DSStoreRecord(filename: ".background", code: "Iloc", value: .blob(makeIlocBlob(x: 160, y: hiddenMetadataY))),
        DSStoreRecord(filename: ".fseventsd", code: "Iloc", value: .blob(makeIlocBlob(x: 300, y: hiddenMetadataY))),
        DSStoreRecord(filename: ".Trashes", code: "Iloc", value: .blob(makeIlocBlob(x: 440, y: hiddenMetadataY + 120))),
        DSStoreRecord(filename: ".VolumeIcon.icns", code: "Iloc", value: .blob(makeIlocBlob(x: 440, y: hiddenMetadataY))),
        DSStoreRecord(filename: "Applications", code: "Iloc", value: .blob(makeIlocBlob(x: applicationsCenter.x, y: applicationsCenter.y))),
        DSStoreRecord(filename: "MiFiBar.app", code: "Iloc", value: .blob(makeIlocBlob(x: appIconCenter.x, y: appIconCenter.y))),
    ]

    // Finder compares filenames case-insensitively by UTF-16 code units, then by 4-char record code.
    records.sort { a, b in
        let fa = a.filename.lowercased()
        let fb = b.filename.lowercased()
        if fa != fb {
            return fa.utf16.lexicographicallyPrecedes(fb.utf16)
        }
        return a.code < b.code
    }

    // Build B-tree leaf node (4096-byte page at buddy offset 0x1000)
    var leaf = BigEndianWriter()
    leaf.writeUInt32(0)                       // P = 0 (leaf node)
    leaf.writeUInt32(UInt32(records.count))   // Record count
    for rec in records {
        leaf.writeBytes(rec.encoded())
    }
    guard leaf.data.count <= 4096 else {
        throw NSError(domain: "DMGAssets", code: 11, userInfo: [NSLocalizedDescriptionKey: "DS_Store leaf exceeded 4096 bytes"])
    }
    var block2 = leaf.data
    block2.append(Data(repeating: 0, count: 4096 - block2.count))

    // Build DSDB superblock (32-byte block at buddy offset 0x0040)
    var dsdb = BigEndianWriter()
    dsdb.writeUInt32(2)                       // Root node block ID = 2
    dsdb.writeUInt32(0)                       // Tree height (0 = single leaf)
    dsdb.writeUInt32(UInt32(records.count))   // Total records
    dsdb.writeUInt32(1)                       // Total nodes
    dsdb.writeUInt32(4096)                    // B-tree page size
    dsdb.writeBytes(Data(repeating: 0, count: 12))
    let block1 = dsdb.data

    // Build Buddy Allocator metadata block (2048-byte block at buddy offset 0x2000)
    var alloc = BigEndianWriter()
    alloc.writeUInt32(3)                      // Block count = 3
    alloc.writeUInt32(0)                      // Reserved = 0
    let blockAddrs: [UInt32] = [
        0x2000 | 11,                          // Block 0: offset 0x2000, size 2^11 (2048)
        0x0040 | 5,                           // Block 1: offset 0x0040, size 2^5  (32)
        0x1000 | 12,                          // Block 2: offset 0x1000, size 2^12 (4096)
    ]
    for i in 0..<256 {
        alloc.writeUInt32(i < blockAddrs.count ? blockAddrs[i] : 0)
    }
    // TOC directory: 1 entry ("DSDB" -> block 1)
    alloc.writeUInt32(1)
    alloc.writeUInt8(4)
    alloc.writeASCII("DSDB")
    alloc.writeUInt32(1)

    // Exact power-of-two buddy free lists for allocated {0x00..0x1F, 0x40..0x5F, 0x1000..0x1FFF, 0x2000..0x27FF}
    let freeLists: [Int: [UInt32]] = [
        5: [0x0020, 0x0060],
        7: [0x0080],
        8: [0x0100],
        9: [0x0200],
        10: [0x0400],
        11: [0x0800, 0x2800],
        12: [0x3000],
        14: [0x4000],
        15: [0x8000],
        16: [0x0001_0000],
        17: [0x0002_0000],
        18: [0x0004_0000],
        19: [0x0008_0000],
        20: [0x0010_0000],
        21: [0x0020_0000],
        22: [0x0040_0000],
        23: [0x0080_0000],
        24: [0x0100_0000],
        25: [0x0200_0000],
        26: [0x0400_0000],
        27: [0x0800_0000],
        28: [0x1000_0000],
        29: [0x2000_0000],
        30: [0x4000_0000],
    ]
    for width in 0..<32 {
        let offsets = freeLists[width] ?? []
        alloc.writeUInt32(UInt32(offsets.count))
        for off in offsets {
            alloc.writeUInt32(off)
        }
    }
    guard alloc.data.count <= 2048 else {
        throw NSError(domain: "DMGAssets", code: 12, userInfo: [NSLocalizedDescriptionKey: "Allocator exceeded 2048 bytes"])
    }
    var block0 = alloc.data
    block0.append(Data(repeating: 0, count: 2048 - block0.count))

    // Assemble final Bud1 file (4-byte alignment prefix + 0x2800 buddy arena = 10,244 bytes)
    var arena = Data(repeating: 0, count: 0x2800)
    var header = BigEndianWriter()
    header.writeASCII("Bud1", fixedLength: 4)
    header.writeUInt32(0x2000)                // Allocator offset
    header.writeUInt32(0x0800)                // Allocator size (2048)
    header.writeUInt32(0x2000)                // Allocator offset copy
    arena.replaceSubrange(0..<header.data.count, with: header.data)
    arena.replaceSubrange(0x0040..<(0x0040 + block1.count), with: block1)
    arena.replaceSubrange(0x1000..<(0x1000 + block2.count), with: block2)
    arena.replaceSubrange(0x2000..<(0x2000 + block0.count), with: block0)

    var file = BigEndianWriter()
    file.writeUInt32(1)                       // Standard 4-byte alignment prefix
    file.writeBytes(arena)

    let dsStoreURL = URL(fileURLWithPath: mountPath).appendingPathComponent(".DS_Store")
    try file.data.write(to: dsStoreURL, options: .atomic)
}
