import Flutter
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private let channelName = "com.smrtledger/portable_file"
  private var pendingPickResult: FlutterResult?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: channelName,
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "pickExternalFile":
        self.presentDocumentPicker(result: result)
      case "readBookmark":
        guard let args = call.arguments as? [String: Any],
              let bookmarkB64 = args["bookmark"] as? String else {
          result(FlutterError(code: "ARG", message: "Missing bookmark", details: nil))
          return
        }
        self.readSecurityScopedBookmark(bookmarkB64, result: result)
      case "writeBookmark":
        guard let args = call.arguments as? [String: Any],
              let bookmarkB64 = args["bookmark"] as? String,
              let typed = args["bytes"] as? FlutterStandardTypedData else {
          result(FlutterError(code: "ARG", message: "Missing bookmark or bytes", details: nil))
          return
        }
        self.writeSecurityScopedBookmark(bookmarkB64, data: typed.data, result: result)
      case "statBookmark":
        guard let args = call.arguments as? [String: Any],
              let bookmarkB64 = args["bookmark"] as? String else {
          result(FlutterError(code: "ARG", message: "Missing bookmark", details: nil))
          return
        }
        self.statSecurityScopedBookmark(bookmarkB64, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func activeViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    for scene in scenes {
      if let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
        return root
      }
    }
    return scenes.first?.windows.first?.rootViewController
  }

  private func presentDocumentPicker(result: @escaping FlutterResult) {
    guard pendingPickResult == nil else {
      result(FlutterError(code: "BUSY", message: "Document picker already open", details: nil))
      return
    }
    guard let presenter = activeViewController() else {
      result(FlutterError(code: "NO_VC", message: "No active view controller", details: nil))
      return
    }
    pendingPickResult = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data, UTType.item], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingPickResult?(nil)
    pendingPickResult = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let res = pendingPickResult else { return }
    pendingPickResult = nil
    guard let url = urls.first else {
      res(nil)
      return
    }
    let accessed = url.startAccessingSecurityScopedResource()
    defer {
      if accessed { url.stopAccessingSecurityScopedResource() }
    }
    do {
      let data = try Data(contentsOf: url)
      let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
      let modDate = (attrs?[.modificationDate] as? Date) ?? Date()
      let writable = FileManager.default.isWritableFile(atPath: url.path)
      res([
        "bookmark": bookmark.base64EncodedString(),
        "fileName": url.lastPathComponent,
        "sizeBytes": data.count,
        "lastModifiedMs": Int(modDate.timeIntervalSince1970 * 1000.0),
        "canWrite": writable,
        "bytes": FlutterStandardTypedData(bytes: data)
      ])
    } catch {
      res(FlutterError(code: "PICK_READ", message: error.localizedDescription, details: nil))
    }
  }

  private func resolveBookmark(_ bookmarkB64: String) throws -> URL {
    guard let data = Data(base64Encoded: bookmarkB64) else {
      throw NSError(domain: "smrt", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid bookmark"])
    }
    var stale = false
    return try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
  }

  private func readSecurityScopedBookmark(_ bookmarkB64: String, result: FlutterResult) {
    do {
      let url = try resolveBookmark(bookmarkB64)
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      let data = try Data(contentsOf: url)
      result(FlutterStandardTypedData(bytes: data))
    } catch {
      result(FlutterError(code: "READ", message: error.localizedDescription, details: nil))
    }
  }

  private func writeSecurityScopedBookmark(_ bookmarkB64: String, data: Data, result: FlutterResult) {
    do {
      let url = try resolveBookmark(bookmarkB64)
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      try data.write(to: url, options: .atomic)
      let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
      let modDate = (attrs?[.modificationDate] as? Date) ?? Date()
      result([
        "fileName": url.lastPathComponent,
        "sizeBytes": data.count,
        "lastModifiedMs": Int(modDate.timeIntervalSince1970 * 1000.0)
      ])
    } catch {
      result(FlutterError(code: "WRITE", message: error.localizedDescription, details: nil))
    }
  }

  private func statSecurityScopedBookmark(_ bookmarkB64: String, result: FlutterResult) {
    do {
      let url = try resolveBookmark(bookmarkB64)
      let accessed = url.startAccessingSecurityScopedResource()
      defer { if accessed { url.stopAccessingSecurityScopedResource() } }
      let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
      let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
      let modDate = (attrs[.modificationDate] as? Date) ?? Date()
      result([
        "fileName": url.lastPathComponent,
        "sizeBytes": size,
        "lastModifiedMs": Int(modDate.timeIntervalSince1970 * 1000.0)
      ])
    } catch {
      result(FlutterError(code: "STAT", message: error.localizedDescription, details: nil))
    }
  }
}
