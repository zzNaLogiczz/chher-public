import CryptoKit
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private lazy var imageUpload = ImageUploadBridge()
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
          // The scheme also belongs to Magnifier, so check this app's install marker.
          let marker = Bundle.main.bundleURL.deletingLastPathComponent()
            .appendingPathComponent("_TrollStore")
          result(FileManager.default.fileExists(atPath: marker.path))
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
