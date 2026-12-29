import CryptoKit
import Flutter
import Photos
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private lazy var imageUpload = ImageUploadBridge()
  private lazy var museumFiles = MuseumFilesBridge()
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    let messenger = engineBridge.applicationRegistrar.messenger()
    FlutterMethodChannel(name: "chh/update", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        switch call.method {
        case "openAppSettings":
          guard let url = URL(string: UIApplication.openSettingsURLString) else {
            result(false)
            return
          }
          UIApplication.shared.open(url, options: [:]) { result($0) }
        case "isTrollStoreManaged":
          // The scheme also belongs to Magnifier, so check how this app was installed.
          result(AppDelegate.isTrollStoreManaged())
        case "verifySignature":
          result(AppDelegate.verifyUpdateSignature(call.arguments))
        case "appInfo":
          do {
            let files = FileManager.default
            let support = try files.url(
              for: .applicationSupportDirectory, in: .userDomainMask,
              appropriateFor: nil, create: true
            )
            let caches = try files.url(
              for: .cachesDirectory, in: .userDomainMask,
              appropriateFor: nil, create: true
            )
            let bundle = Bundle.main
            var info: [String: Any] = [
              "filesDir": support.path,
              "cacheDir": caches.path,
              "abi": "arm64",
            ]
            info["packageName"] = bundle.bundleIdentifier
            info["versionName"] = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString")
            if let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
              info["versionCode"] = Int(build)
            }
            result(info)
          } catch {
            result(FlutterError(code: "app_paths", message: nil, details: nil))
          }
        default:
          result(FlutterMethodNotImplemented)
        }
      }

    FlutterMethodChannel(name: "chh/files", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard let self else {
          result(FlutterMethodNotImplemented)
          return
        }
        self.museumFiles.handle(call, result: result)
      }

    FlutterMethodChannel(name: "chh/image", binaryMessenger: messenger)
      .setMethodCallHandler { [weak self] call, result in
        guard call.method == "save" else {
          if let self {
            self.imageUpload.handle(call, result: result)
          } else {
            result(FlutterMethodNotImplemented)
          }
          return
        }
        // 带名字的(馆藏长图)按原文件入库,相册里记的就是这个名字,也不重新编码。
        if let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          let name = args["name"] as? String
        {
          Self.saveToPhotos(URL(fileURLWithPath: path), name: name, result: result)
          return
        }
        guard let self = self,
          let args = call.arguments as? [String: Any],
          let path = args["path"] as? String,
          let image = UIImage(contentsOfFile: path)
        else {
          result(false)
          return
        }

        let context = Unmanaged.passRetained(PhotoSaveResult(result)).toOpaque()
        UIImageWriteToSavedPhotosAlbum(
          image, self, #selector(self.photo(_:didFinishSavingWithError:contextInfo:)), context
        )
      }
  }

  private static func saveToPhotos(_ url: URL, name: String, result: @escaping FlutterResult) {
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      guard status == .authorized || status == .limited else {
        DispatchQueue.main.async { result(false) }
        return
      }
      PHPhotoLibrary.shared().performChanges {
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = name
        PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: options)
      } completionHandler: { saved, _ in
        DispatchQueue.main.async { result(saved) }
      }
    }
  }

  /// TrollStore marks the bundle container with `_TrollStore` (TrollStore Lite uses
  /// `_TrollStoreLite`), but the sandbox may hide that file from the app. On a device,
  /// an app without a provisioning profile also counts: the IPA is ldid-signed, and only
  /// TrollStore (or a jailbreak) installs it unchanged. Re-signed sideloads embed a profile.
  private static func isTrollStoreManaged() -> Bool {
    let container = Bundle.main.bundleURL.deletingLastPathComponent()
    let marked = ["_TrollStore", "_TrollStoreLite"].contains {
      FileManager.default.fileExists(atPath: container.appendingPathComponent($0).path)
    }
    #if targetEnvironment(simulator)
      return marked
    #else
      let profile = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
      return marked || profile == nil
    #endif
  }

  private static func verifyUpdateSignature(_ arguments: Any?) -> Bool {
    guard let args = arguments as? [String: Any],
      let publicKey = args["publicKey"] as? FlutterStandardTypedData,
      let payload = args["payload"] as? FlutterStandardTypedData,
      let signature = args["signature"] as? FlutterStandardTypedData,
      let key = try? P256.Signing.PublicKey(derRepresentation: publicKey.data),
      let ecdsa = try? P256.Signing.ECDSASignature(derRepresentation: signature.data)
    else {
      return false
    }
    return key.isValidSignature(ecdsa, for: payload.data)
  }

  @objc private func photo(
    _ image: UIImage, didFinishSavingWithError error: Error?,
    contextInfo: UnsafeMutableRawPointer?
  ) {
    guard let contextInfo = contextInfo else { return }
    let pending = Unmanaged<PhotoSaveResult>.fromOpaque(contextInfo).takeRetainedValue()
    pending.reply(error == nil)
  }
}

private final class PhotoSaveResult {
  let reply: FlutterResult

  init(_ reply: @escaping FlutterResult) {
    self.reply = reply
  }
}

/// 馆藏导出的系统交互:分享、存到文件、选备份包。
private final class MuseumFilesBridge: NSObject, UIDocumentPickerDelegate {
  private var pending: FlutterResult?
  private var picking = false

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    guard let presenter = Self.presenter() else {
      result(FlutterError(code: "no_presenter", message: nil, details: nil))
      return
    }
    switch call.method {
    case "share":
      let urls = (args["paths"] as? [String] ?? []).map { URL(fileURLWithPath: $0) }
      guard !urls.isEmpty else {
        result(FlutterError(code: "share_failed", message: nil, details: nil))
        return
      }
      let sheet = UIActivityViewController(activityItems: urls, applicationActivities: nil)
      // iPad 要求弹出框有来源位置。
      sheet.popoverPresentationController?.sourceView = presenter.view
      sheet.popoverPresentationController?.sourceRect = CGRect(
        x: presenter.view.bounds.midX, y: presenter.view.bounds.maxY, width: 0, height: 0)
      presenter.present(sheet, animated: true)
      result(nil)
    case "saveTo":
      guard pending == nil, let path = args["path"] as? String else {
        result(FlutterError(code: "save_failed", message: nil, details: nil))
        return
      }
      let picker = UIDocumentPickerViewController(
        forExporting: [URL(fileURLWithPath: path)], asCopy: true)
      present(picker, picking: false, from: presenter, result: result)
    case "pick":
      guard pending == nil else {
        result(FlutterError(code: "pick_failed", message: nil, details: nil))
        return
      }
      let picker = UIDocumentPickerViewController(
        forOpeningContentTypes: [.data], asCopy: true)
      present(picker, picking: true, from: presenter, result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func present(
    _ picker: UIDocumentPickerViewController, picking: Bool,
    from presenter: UIViewController, result: @escaping FlutterResult
  ) {
    self.picking = picking
    pending = result
    picker.delegate = self
    // 下滑关掉时不一定有回调,全屏呈现保证只能从按钮退出。
    picker.modalPresentationStyle = .fullScreen
    presenter.present(picker, animated: true)
  }

  func documentPicker(
    _ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]
  ) {
    finish(picking ? urls.first?.path : true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    finish(picking ? nil : false)
  }

  private func finish(_ value: Any?) {
    pending?(value)
    pending = nil
  }

  private static func presenter() -> UIViewController? {
    var presenter = UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .filter { $0.activationState == .foregroundActive }
      .flatMap { $0.windows }
      .first(where: \.isKeyWindow)?
      .rootViewController
    while let current = presenter?.presentedViewController { presenter = current }
    return presenter
  }
}
