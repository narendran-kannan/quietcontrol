#!/usr/bin/env swift
//
// Render the clean-room QuietControl app icon as the PNG files of a macOS
// .iconset directory. Run scripts/make-app-icon.sh to regenerate
// packaging/appstore/AppIcon.icns and Assets.xcassets/AppIcon.appiconset.
//
// The artwork is original vector drawing (rounded gradient tile, headphones
// silhouette and three equalizer bars). It uses no third-party artwork or
// vendor imagery.
//
// Usage: swift scripts/render-app-icon.swift <output.iconset>

import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
  FileHandle.standardError.write(Data("usage: render-app-icon.swift <output.iconset>\n".utf8))
  exit(2)
}

let outputDirectory = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)

let variants: [(name: String, pixels: Int)] = [
  ("icon_16x16.png", 16),
  ("icon_16x16@2x.png", 32),
  ("icon_32x32.png", 32),
  ("icon_32x32@2x.png", 64),
  ("icon_128x128.png", 128),
  ("icon_128x128@2x.png", 256),
  ("icon_256x256.png", 256),
  ("icon_256x256@2x.png", 512),
  ("icon_512x512.png", 512),
  ("icon_512x512@2x.png", 1024),
]

func drawIcon(pixels: Int) throws -> Data {
  guard
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: pixels,
      pixelsHigh: pixels,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    )
  else {
    throw NSError(domain: "QuietControlIcon", code: 1)
  }
  rep.size = NSSize(width: pixels, height: pixels)

  NSGraphicsContext.saveGraphicsState()
  defer { NSGraphicsContext.restoreGraphicsState() }
  guard let graphicsContext = NSGraphicsContext(bitmapImageRep: rep) else {
    throw NSError(domain: "QuietControlIcon", code: 2)
  }
  NSGraphicsContext.current = graphicsContext
  graphicsContext.imageInterpolation = .high
  graphicsContext.shouldAntialias = true

  // Work in a 1024x1024 coordinate space (AppKit origin at bottom-left) so
  // every size is drawn from the same vector description.
  let s = CGFloat(pixels) / 1024.0
  let transform = NSAffineTransform()
  transform.scale(by: s)
  transform.concat()

  let tileRect = NSRect(x: 100, y: 100, width: 824, height: 824)
  let tile = NSBezierPath(roundedRect: tileRect, xRadius: 186, yRadius: 186)

  // Soft drop shadow beneath the tile.
  let shadow = NSShadow()
  shadow.shadowColor = NSColor(calibratedWhite: 0, alpha: 0.30)
  shadow.shadowBlurRadius = 26
  shadow.shadowOffset = NSSize(width: 0, height: -12)
  NSGraphicsContext.saveGraphicsState()
  shadow.set()
  NSColor(calibratedRed: 0.07, green: 0.16, blue: 0.42, alpha: 1).setFill()
  tile.fill()
  NSGraphicsContext.restoreGraphicsState()

  // Indigo-to-teal gradient tile.
  let gradient = NSGradient(
    colors: [
      NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.46, alpha: 1),
      NSColor(calibratedRed: 0.09, green: 0.33, blue: 0.62, alpha: 1),
      NSColor(calibratedRed: 0.06, green: 0.62, blue: 0.62, alpha: 1),
    ]
  )
  gradient?.draw(in: tile, angle: 58)

  // Subtle inner edge highlight.
  NSGraphicsContext.saveGraphicsState()
  tile.addClip()
  let highlight = NSBezierPath(ovalIn: NSRect(x: 120, y: 560, width: 780, height: 520))
  NSColor(calibratedWhite: 1, alpha: 0.10).setFill()
  highlight.fill()
  NSGraphicsContext.restoreGraphicsState()

  let white = NSColor(calibratedWhite: 1, alpha: 0.98)

  // Headphone band: a thick rounded arc.
  let band = NSBezierPath()
  band.appendArc(
    withCenter: NSPoint(x: 512, y: 478),
    radius: 224,
    startAngle: 0,
    endAngle: 180,
    clockwise: false
  )
  band.lineWidth = 58
  band.lineCapStyle = .round
  white.setStroke()
  band.stroke()

  // Earcups: two tall rounded capsules.
  let cupWidth: CGFloat = 92
  let cupHeight: CGFloat = 218
  for centerX in [512 - 244, 512 + 244] {
    let cup = NSBezierPath(
      roundedRect: NSRect(
        x: CGFloat(centerX) - cupWidth / 2,
        y: 396 - cupHeight / 2,
        width: cupWidth,
        height: cupHeight
      ),
      xRadius: cupWidth / 2,
      yRadius: cupWidth / 2
    )
    white.setFill()
    cup.fill()
  }

  // Three equalizer bars inside the band, suggesting listening-mode control.
  let bars: [(x: CGFloat, height: CGFloat)] = [
    (512 - 52, 62),
    (512, 126),
    (512 + 52, 62),
  ]
  for bar in bars {
    let barWidth: CGFloat = 26
    let barPath = NSBezierPath(
      roundedRect: NSRect(
        x: bar.x - barWidth / 2,
        y: 458 - bar.height / 2,
        width: barWidth,
        height: bar.height
      ),
      xRadius: barWidth / 2,
      yRadius: barWidth / 2
    )
    NSColor(calibratedWhite: 1, alpha: 0.92).setFill()
    barPath.fill()
  }

  guard let png = rep.representation(using: .png, properties: [:]) else {
    throw NSError(domain: "QuietControlIcon", code: 3)
  }
  return png
}

// Render each unique pixel size once, then write the iconset filenames.
var cache: [Int: Data] = [:]
for variant in variants {
  if cache[variant.pixels] == nil {
    cache[variant.pixels] = try drawIcon(pixels: variant.pixels)
  }
  guard let data = cache[variant.pixels] else { continue }
  try data.write(to: outputDirectory.appendingPathComponent(variant.name))
}
print("Rendered \(variants.count) icon files to \(outputDirectory.path)")
