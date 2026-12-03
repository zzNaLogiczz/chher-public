import Flutter
import ImageIO
import Photos
import PhotosUI
import UIKit
import UniformTypeIdentifiers

final class ImageUploadBridge: NSObject, PHPickerViewControllerDelegate {
  private let worker = DispatchQueue(label: "chh.image.upload")
  private let files = FileManager.default
  private let directory = FileManager.default.temporaryDirectory
    .appendingPathComponent("chh_upload", isDirectory: true)
  private var pendingPick: FlutterResult?
  private var sources: [Int: UploadSource] = [:]
  private var nextHandle = 1

  override init() {
    super.init()
    try? files.removeItem(at: directory)
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    if call.method == "pick" {
      pick(args["max"] as? Int ?? 1, result: result)
      return
    }
    worker.async {
      let value: Any?
      do {
        value = try self.process(call.method, args: args)
      } catch {
        value = FlutterError(code: "image_failed", message: nil, details: nil)
      }
      DispatchQueue.main.async { result(value) }
    }
  }

  private func pick(_ limit: Int, result: @escaping FlutterResult) {
    let window = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first(where: \.isKeyWindow)
    guard pendingPick == nil, var presenter = window?.rootViewController else {
      result(FlutterError(code: "no_picker", message: nil, details: nil))
      return
    }
    while let current = presenter.presentedViewController { presenter = current }
    var configuration = PHPickerConfiguration(photoLibrary: .shared())
    configuration.filter = .images
    configuration.selectionLimit = max(1, limit)
    configuration.preferredAssetRepresentationMode = .current
    let picker = PHPickerViewController(configuration: configuration)
    picker.delegate = self
    pendingPick = result
    presenter.present(picker, animated: true)
  }

  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    copy(results[...], paths: [])
  }

  private func copy(_ results: ArraySlice<PHPickerResult>, paths: [String]) {
    guard let provider = results.first?.itemProvider else {
      pendingPick?(paths)
      pendingPick = nil
      return
    }
    let type = provider.registeredTypeIdentifiers.first {
      UTType($0)?.conforms(to: .image) == true
    } ?? UTType.image.identifier
    provider.loadFileRepresentation(forTypeIdentifier: type) { url, _ in
      // The provider removes its file when this callback returns.
      let copy: URL? = url.flatMap { original in
        let image = CGImageSourceCreateWithURL(original as CFURL, nil)
        let imageType = image.flatMap { CGImageSourceGetType($0) }.flatMap { UTType($0 as String) }
        let ext = imageType?.preferredFilenameExtension ?? "img"
        do {
          try self.files.createDirectory(at: self.directory, withIntermediateDirectories: true)
          let target = self.directory.appendingPathComponent("\(UUID()).\(ext)")
          try self.files.copyItem(at: original, to: target)
          return target
        } catch {
          return nil
        }
      }
      DispatchQueue.main.async {
        if let copy {
          self.copy(results.dropFirst(), paths: paths + [copy.absoluteString])
        } else {
          for path in paths {
            if let url = URL(string: path) { try? self.files.removeItem(at: url) }
          }
          self.pendingPick?(FlutterError(code: "image_failed", message: nil, details: nil))
          self.pendingPick = nil
        }
      }
    }
  }

  private func process(_ method: String, args: [String: Any]) throws -> Any? {
    let handle = args["handle"] as? Int ?? 0
    switch method {
    case "open":
      guard (args["colorSpace"] as? String ?? "srgb") == "srgb",
        let value = args["uri"] as? String, let url = URL(string: value), url.isFileURL,
        contains(url, in: files.temporaryDirectory) || isDraftSource(url)
      else { throw ImageUploadError.invalidImage }
      let source = try UploadSource(url)
      let id = nextHandle
      nextHandle += 1
      sources[id] = source
      return [
        "handle": id, "width": source.width, "height": source.height,
        "format": source.format, "size": source.size,
      ]
    case "encode":
      guard args["stripMetadata"] as? Bool != false, let source = sources[handle],
        let side = args["maxSide"] as? Int, let quality = args["quality"] as? Int
      else { throw ImageUploadError.invalidImage }
      let png = args["format"] as? String == "png"
      let (data, width, height) = try source.encode(side: side, quality: quality, png: png)
      return try write(data, width: width, height: height, ext: png ? "png" : "jpg")
    case "original":
      guard let source = sources[handle], let gif = source.gif else {
        throw ImageUploadError.invalidImage
      }
      return try write(gif, width: source.width, height: source.height, ext: "gif")
    case "close":
      sources.removeValue(forKey: handle)
      return nil
    case "discard":
      if let path = args["path"] as? String {
        let file = URL(fileURLWithPath: path)
        let cameraDirectory = files.temporaryDirectory.appendingPathComponent("chhers-camera")
        if contains(file, in: directory) ||
            file.resolvingSymlinksInPath().deletingLastPathComponent().path ==
              cameraDirectory.resolvingSymlinksInPath().path {
          try? files.removeItem(at: file)
        }
      }
      return nil
    default:
      return FlutterMethodNotImplemented
    }
  }

  private func contains(_ url: URL, in base: URL) -> Bool {
    url.resolvingSymlinksInPath().path.hasPrefix(base.resolvingSymlinksInPath().path + "/")
  }

  private func isDraftSource(_ url: URL) -> Bool {
    guard let support = files.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return false }
    let base = support.resolvingSymlinksInPath().path + "/thread-drafts-v1/"
    let source = url.resolvingSymlinksInPath()
    guard source.path.hasPrefix(base) else { return false }
    let parts = source.path.dropFirst(base.count).split(separator: "/")
    guard parts.count == 3 && parts[1] == "photos" else { return false }
    let draft = parts[0]
    let reply = draft.split(separator: "-", omittingEmptySubsequences: false)
    let isReply = reply.count == 3 && reply[0] == "reply"
      && reply.dropFirst().allSatisfy { !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }
    return (isReply || draft.utf8.allSatisfy { (48...57).contains($0) })
      && (try? source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
  }

  private func write(_ data: Data, width: Int, height: Int, ext: String) throws -> [String: Any] {
    try files.createDirectory(at: directory, withIntermediateDirectories: true)
    let target = directory.appendingPathComponent("\(UUID()).\(ext)")
    try data.write(to: target, options: .atomic)
    return ["path": target.path, "size": data.count, "width": width, "height": height]
  }
}

private enum ImageUploadError: Error {
  case invalidImage
}

private final class UploadSource {
  let width: Int
  let height: Int
  let size: Int
  let format: String
  let gif: Data?
  private let image: CGImage?
  private var scaled: CGImage?

  init(_ url: URL) throws {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let identifier = CGImageSourceGetType(source)
    else { throw ImageUploadError.invalidImage }
    let type = UTType(identifier as String)
    size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    switch type {
    case .jpeg: format = "jpeg"
    case .png: format = "png"
    case .gif: format = "gif"
    default: format = "unknown"
    }
    if format == "gif" {
      let data = try Data(contentsOf: url)
      guard data.count >= 10 else { throw ImageUploadError.invalidImage }
      width = Int(data[6]) | Int(data[7]) << 8
      height = Int(data[8]) | Int(data[9]) << 8
      guard width > 0, height > 0 else { throw ImageUploadError.invalidImage }
      gif = data
      image = nil
    } else {
      let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 4096,
      ]
      guard let upright = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
      else { throw ImageUploadError.invalidImage }
      width = upright.width
      height = upright.height
      gif = nil
      image = try Self.raster(upright, width: width, height: height, alpha: Self.hasAlpha(upright))
    }
  }

  func encode(side: Int, quality: Int, png: Bool) throws -> (Data, Int, Int) {
    guard let image else { throw ImageUploadError.invalidImage }
    let factor = min(1, Double(max(1, side)) / Double(max(width, height)))
    let w = max(1, Int((Double(width) * factor).rounded()))
    let h = max(1, Int((Double(height) * factor).rounded()))
    let alpha = png && Self.hasAlpha(image)
    let pixels: CGImage
    if w == width, h == height, alpha == Self.hasAlpha(image) {
      pixels = image
    } else if let cached = scaled, cached.width == w, cached.height == h,
      Self.hasAlpha(cached) == alpha
    {
      pixels = cached
    } else {
      pixels = try Self.raster(image, width: w, height: h, alpha: alpha)
      scaled = pixels
    }
    let data = NSMutableData()
    let type = png ? UTType.png : UTType.jpeg
    let options = [kCGImageDestinationLossyCompressionQuality: Double(quality) / 100]
    guard let encoder = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)
    else { throw ImageUploadError.invalidImage }
    CGImageDestinationAddImage(encoder, pixels, png ? nil : options as CFDictionary)
    guard CGImageDestinationFinalize(encoder) else { throw ImageUploadError.invalidImage }
    let encoded = data as Data
    let clean = try png ? Self.withoutPngMetadata(encoded) : Self.withoutAppMetadata(encoded)
    return (clean, w, h)
  }

  private static func hasAlpha(_ image: CGImage) -> Bool {
    [.first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly].contains(image.alphaInfo)
  }

  private static func raster(_ image: CGImage, width: Int, height: Int, alpha: Bool) throws -> CGImage {
    let mode: CGImageAlphaInfo = alpha ? .premultipliedLast : .noneSkipLast
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
      let context = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: space, bitmapInfo: mode.rawValue
      )
    else { throw ImageUploadError.invalidImage }
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    if !alpha {
      context.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
      context.fill(bounds)
    }
    context.interpolationQuality = .high
    context.draw(image, in: bounds)
    guard let result = context.makeImage() else { throw ImageUploadError.invalidImage }
    return result
  }

  // ImageIO appends an EXIF section even when no source properties are supplied.
  private static func withoutAppMetadata(_ jpeg: Data) throws -> Data {
    var clean = Data(jpeg.prefix(2))
    var offset = 2
    while offset + 4 <= jpeg.count, jpeg[offset] == 0xff {
      let marker = jpeg[offset + 1]
      if marker == 0xda {
        clean.append(jpeg[offset...])
        return clean
      }
      let length = Int(jpeg[offset + 2]) << 8 | Int(jpeg[offset + 3])
      let end = offset + 2 + length
      guard length >= 2, end <= jpeg.count else { break }
      if !(0xe1...0xef).contains(marker), marker != 0xfe {
        clean.append(jpeg[offset..<end])
      }
      offset = end
    }
    throw ImageUploadError.invalidImage
  }

  private static func withoutPngMetadata(_ png: Data) throws -> Data {
    var clean = Data(png.prefix(8))
    var offset = 8
    while offset + 12 <= png.count {
      var length = 0
      for index in offset..<(offset + 4) { length = length << 8 | Int(png[index]) }
      let end = offset + 12 + length
      guard end <= png.count else { break }
      let type = png[(offset + 4)..<(offset + 8)]
      if png[offset + 4] & 0x20 == 0 || type.elementsEqual("sRGB".utf8) ||
        type.elementsEqual("tRNS".utf8)
      {
        clean.append(png[offset..<end])
      }
      if type.elementsEqual("IEND".utf8) { return clean }
      offset = end
    }
    throw ImageUploadError.invalidImage
  }
}
