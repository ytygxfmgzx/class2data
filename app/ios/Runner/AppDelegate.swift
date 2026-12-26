import Flutter
import Photos
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let photoGalleryChannelName = "com.class2data.class2data/photo_gallery"

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let photoChannel = FlutterMethodChannel(
      name: photoGalleryChannelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    photoChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "saveImageToGallery" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard
        let args = call.arguments as? [String: Any],
        let sourcePath = args["sourceFilePath"] as? String,
        !sourcePath.isEmpty
      else {
        result(FlutterError(code: "INVALID_ARGS", message: "缺少图片路径", details: nil))
        return
      }
      self?.saveImageToGallery(sourcePath: sourcePath, result: result)
    }
  }

  private func saveImageToGallery(sourcePath: String, result: @escaping FlutterResult) {
    let fileURL = URL(fileURLWithPath: sourcePath)
    guard FileManager.default.fileExists(atPath: sourcePath) else {
      result(FlutterError(code: "FILE_NOT_FOUND", message: "照片文件不存在，无法保存", details: nil))
      return
    }

    let handleAuthorization: (PHAuthorizationStatus) -> Void = { status in
      let isAllowed: Bool
      if #available(iOS 14, *) {
        isAllowed = (status == .authorized || status == .limited)
      } else {
        isAllowed = (status == .authorized)
      }

      guard isAllowed else {
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "PERMISSION_DENIED",
              message: "未获得相册写入权限，请在系统设置中开启",
              details: nil
            )
          )
        }
        return
      }

      PHPhotoLibrary.shared().performChanges({
        let request = PHAssetCreationRequest.forAsset()
        request.addResource(with: .photo, fileURL: fileURL, options: nil)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result(nil)
          } else {
            result(
              FlutterError(
                code: "SAVE_FAILED",
                message: error?.localizedDescription ?? "保存到相册失败",
                details: nil
              )
            )
          }
        }
      }
    }

    if #available(iOS 14, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: handleAuthorization)
    } else {
      PHPhotoLibrary.requestAuthorization(handleAuthorization)
    }
  }
}
