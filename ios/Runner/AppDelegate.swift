import AVFoundation
import ContactsUI
import CoreBluetooth
import CryptoKit
import Flutter
import LocalAuthentication
import Security
import UIKit
import UniformTypeIdentifiers
import Vision

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private let files = PortableFiles.shared

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    files.attach(to: engineBridge.applicationRegistrar.messenger())
    PhoneTools.shared.attach(to: engineBridge.applicationRegistrar.messenger())
    LaunchTasks.shared.attach(to: engineBridge.applicationRegistrar.messenger())
  }
}

/// What was tapped in the menu of the app icon, until the app asks for it.
final class LaunchTasks {
  static let shared = LaunchTasks()

  private var channel: FlutterMethodChannel?
  private var task: String?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.smrtledger/launch", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "takeTask" else { return result(FlutterMethodNotImplemented) }
      result(self?.task)
      self?.task = nil
    }
  }

  func choose(_ name: String) {
    task = name
    channel?.invokeMethod("taskChosen", arguments: nil)
  }
}

/// The screen that is in front, so that a picker can be shown above it.
private func topViewController() -> UIViewController? {
  let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
  let window = scenes.flatMap { $0.windows }.first { $0.isKeyWindow } ?? scenes.first?.windows.first
  var top = window?.rootViewController
  while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
  return top
}

/// The phone's contact picker, and playing voice notes from memory so that no copy is written to
/// the phone. The picker hands over only the contacts that are chosen and needs no permission.
final class PhoneTools: NSObject, CNContactPickerDelegate, AVAudioPlayerDelegate {
  static let shared = PhoneTools()

  private var channel: FlutterMethodChannel?
  private var pendingContacts: FlutterResult?
  private var player: AVAudioPlayer?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.smrtledger/phone_tools", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      switch call.method {
      case "pickContacts":
        self.pickContacts(result)
      case "playAudio":
        guard let bytes = (call.arguments as? [String: Any])?["bytes"] as? FlutterStandardTypedData else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        do {
          try self.play(bytes.data)
          result(nil)
        } catch {
          result(FlutterError(code: "AUDIO", message: error.localizedDescription, details: nil))
        }
      case "aesSeal", "aesOpen":
        SystemCipher.run(call, result)
      case "readText":
        guard let bytes = (call.arguments as? [String: Any])?["bytes"] as? FlutterStandardTypedData else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        PhotoText.read(bytes.data, result)
      case "findPrinters":
        BluetoothPrinters.shared.find(result)
      case "printBytes":
        let args = call.arguments as? [String: Any]
        guard let id = args?["id"] as? String, let bytes = args?["bytes"] as? FlutterStandardTypedData else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        BluetoothPrinters.shared.print(id, bytes.data, result)
      case "deviceLock":
        result(DeviceKey.kind())
      case "saveKey", "readKey", "deleteKey":
        let args = call.arguments as? [String: Any]
        guard let id = args?["id"] as? String else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        if call.method == "saveKey", let key = args?["key"] as? FlutterStandardTypedData {
          DeviceKey.save(id, key.data, result)
        } else if call.method == "readKey" {
          DeviceKey.read(id, args?["reason"] as? String ?? "", result)
        } else {
          DeviceKey.delete(id)
          result(nil)
        }
      case "stopAudio":
        self.player?.stop()
        self.player = nil
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func pickContacts(_ result: @escaping FlutterResult) {
    guard pendingContacts == nil, let presenter = topViewController() else {
      return result(FlutterError(code: "BUSY", message: "The contacts could not be shown.", details: nil))
    }
    pendingContacts = result
    let picker = CNContactPickerViewController()
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
    pendingContacts?(nil)
    pendingContacts = nil
  }

  func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
    pendingContacts?(contacts.map(Self.describe))
    pendingContacts = nil
  }

  private static func describe(_ contact: CNContact) -> [String: Any] {
    func text(_ key: String, _ value: () -> String) -> String {
      contact.isKeyAvailable(key) ? value() : ""
    }
    let person = [
      text(CNContactGivenNameKey) { contact.givenName },
      text(CNContactMiddleNameKey) { contact.middleName },
      text(CNContactFamilyNameKey) { contact.familyName },
    ].filter { !$0.isEmpty }.joined(separator: " ")
    let address = contact.isKeyAvailable(CNContactPostalAddressesKey)
      ? contact.postalAddresses.first?.value : nil
    return [
      "name": person,
      "organization": text(CNContactOrganizationNameKey) { contact.organizationName },
      "phones": contact.isKeyAvailable(CNContactPhoneNumbersKey)
        ? contact.phoneNumbers.map { $0.value.stringValue } : [],
      "email": contact.isKeyAvailable(CNContactEmailAddressesKey)
        ? (contact.emailAddresses.first?.value as String?) ?? "" : "",
      "address": [address?.street, address?.city, address?.state]
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", "),
      "city": address?.city ?? "",
    ]
  }

  private func play(_ data: Data) throws {
    player?.stop()
    try AVAudioSession.sharedInstance().setCategory(.playback)
    try AVAudioSession.sharedInstance().setActive(true)
    let player = try AVAudioPlayer(data: data, fileTypeHint: "public.aac-audio")
    player.delegate = self
    self.player = player
    player.play()
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    self.player = nil
    channel?.invokeMethod("audioFinished", arguments: nil)
  }
}

/// Keeps the key of a file in the keychain of this device. It can only be read after Face ID, Touch
/// ID or the passcode of the device, never leaves the device, and is gone when the passcode is removed.
enum DeviceKey {
  private static func query(_ id: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "com.smrtledger.open",
      kSecAttrAccount as String: id,
    ]
  }

  static func kind() -> String? {
    let context = LAContext()
    guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
    _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    switch context.biometryType {
    case .faceID: return "Face ID"
    case .touchID: return "Touch ID"
    default: return "the passcode of this device"
    }
  }

  static func save(_ id: String, _ key: Data, _ result: @escaping FlutterResult) {
    delete(id)
    guard let access = SecAccessControlCreateWithFlags(
      nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
    else {
      return result(FlutterError(code: "KEY", message: "This device cannot keep the key.", details: nil))
    }
    var item = query(id)
    item[kSecAttrAccessControl as String] = access
    item[kSecValueData as String] = key
    let status = SecItemAdd(item as CFDictionary, nil)
    status == errSecSuccess
      ? result(true)
      : result(FlutterError(code: "KEY", message: "This device cannot keep the key (\(status)).", details: nil))
  }

  static func read(_ id: String, _ reason: String, _ result: @escaping FlutterResult) {
    // Waits for the person, so it may not hold up the screen.
    DispatchQueue.global(qos: .userInitiated).async {
      let context = LAContext()
      context.localizedReason = reason
      var item = query(id)
      item[kSecReturnData as String] = true
      item[kSecUseAuthenticationContext as String] = context
      var found: CFTypeRef?
      let status = SecItemCopyMatching(item as CFDictionary, &found)
      DispatchQueue.main.async {
        switch status {
        case errSecSuccess:
          result((found as? Data).map { FlutterStandardTypedData(bytes: $0) })
        case errSecUserCanceled, errSecAuthFailed:
          result(nil)
        default:
          result(FlutterError(code: "GONE", message: "The key is not on this device any more.", details: nil))
        }
      }
    }
  }

  static func delete(_ id: String) {
    SecItemDelete(query(id) as CFDictionary)
  }
}

/// Reads the text on a photo with Vision, which works on the device without a connection.
enum PhotoText {
  static func read(_ data: Data, _ result: @escaping FlutterResult) {
    DispatchQueue.global(qos: .userInitiated).async {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      // Names and numbers on a bill are not words of a language.
      request.usesLanguageCorrection = false
      let reply: Any?
      do {
        try VNImageRequestHandler(data: data, options: [:]).perform([request])
        reply = (request.results ?? []).compactMap { piece -> [String: Any]? in
          guard let text = piece.topCandidates(1).first?.string else { return nil }
          // Vision counts from the bottom of the picture.
          let box = piece.boundingBox
          return [
            "text": text, "left": Double(box.minX), "right": Double(box.maxX),
            "top": Double(1 - box.maxY), "bottom": Double(1 - box.minY),
          ]
        }
      } catch {
        reply = FlutterError(code: "TEXT", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}

/// Lets the app open, read and replace a ledger file where the user keeps it: in Files, iCloud
/// Drive or another provider. Nothing is copied into the app.
final class PortableFiles: NSObject, UIDocumentPickerDelegate {
  static let shared = PortableFiles()

  private var channel: FlutterMethodChannel?
  private var pendingPick: FlutterResult?
  private var openedFile: URL?

  /// iCloud may have to download a file first, so none of this may run on the main thread.
  private let queue = DispatchQueue(label: "com.smrtledger.files", qos: .userInitiated)

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.smrtledger/portable_file", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "pickExternalFile":
        self.presentPicker(result)
      case "takeOpenedFile":
        guard let url = self.openedFile else { return result(nil) }
        self.openedFile = nil
        self.run(result) {
          let file = try self.describe(url)
          // The phone copies a shared photo or PDF into the app. Its place is in the encrypted file only.
          if url.pathExtension.lowercased() != "smrtledg", url.pathComponents.contains("Inbox") {
            try? FileManager.default.removeItem(at: url)
          }
          return file
        }
      case "readFile":
        guard let handle = args?["handle"] as? String else { return result(Self.badCall) }
        self.run(result) {
          try self.withFile(handle) { FlutterStandardTypedData(bytes: try self.read($0)) }
        }
      case "writeFile":
        guard let handle = args?["handle"] as? String,
              let bytes = args?["bytes"] as? FlutterStandardTypedData else {
          return result(Self.badCall)
        }
        self.run(result) {
          try self.withFile(handle) { url in
            try self.write(bytes.data, to: url)
            // Replacing a file can invalidate the old bookmark.
            return ["handle": (try? self.bookmark(url)) ?? handle]
          }
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// A file was tapped in the Files app, or shared to this app.
  func open(_ url: URL) {
    openedFile = url
    channel?.invokeMethod("fileOpened", arguments: nil)
  }

  // MARK: Picking

  private func presentPicker(_ result: @escaping FlutterResult) {
    guard pendingPick == nil else {
      return result(FlutterError(code: "BUSY", message: "The file picker is already open.", details: nil))
    }
    guard let presenter = topViewController() else {
      return result(FlutterError(code: "NO_WINDOW", message: "The file picker could not be shown.", details: nil))
    }
    pendingPick = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.data, UTType.item], asCopy: false)
    picker.delegate = self
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingPick?(nil)
    pendingPick = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let result = pendingPick else { return }
    pendingPick = nil
    guard let url = urls.first else { return result(nil) }
    run(result) { try self.describe(url) }
  }

  // MARK: Files

  private func describe(_ url: URL) throws -> [String: Any] {
    try access(url) {
      let data = try read(url)
      return [
        "handle": try bookmark(url),
        "stableId": "ios:" + url.standardizedFileURL.path,
        "fileName": url.lastPathComponent,
        "canWrite": FileManager.default.isWritableFile(atPath: url.path),
        "bytes": FlutterStandardTypedData(bytes: data),
      ]
    }
  }

  private func bookmark(_ url: URL) throws -> String {
    try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
      .base64EncodedString()
  }

  private func withFile<T>(_ handle: String, _ body: (URL) throws -> T) throws -> T {
    guard let data = Data(base64Encoded: handle) else { throw CocoaError(.fileReadCorruptFile) }
    var stale = false
    let url = try URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale)
    return try access(url) { try body(url) }
  }

  private func access<T>(_ url: URL, _ body: () throws -> T) throws -> T {
    let granted = url.startAccessingSecurityScopedResource()
    defer { if granted { url.stopAccessingSecurityScopedResource() } }
    return try body()
  }

  /// Coordinated, so that iCloud downloads the newest version first.
  private func read(_ url: URL) throws -> Data {
    try coordinate { coordinator, error, finish in
      coordinator.coordinate(readingItemAt: url, options: [], error: error) { u in
        finish(Result { try Data(contentsOf: u) })
      }
    }
  }

  /// Coordinated, so that the change is uploaded and other apps do not write at the same time.
  private func write(_ data: Data, to url: URL) throws {
    try coordinate { coordinator, error, finish in
      coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: error) { u in
        finish(Result {
          do {
            try data.write(to: u, options: .atomic)
          } catch {
            // Some providers allow only the file itself to be written, not a temporary one beside it.
            try data.write(to: u)
          }
        })
      }
    }
  }

  private func coordinate<T>(
    _ body: (NSFileCoordinator, NSErrorPointer, @escaping (Result<T, Error>) -> Void) -> Void
  ) throws -> T {
    var outcome: Result<T, Error>?
    var failure: NSError?
    body(NSFileCoordinator(filePresenter: nil), &failure) { outcome = $0 }
    if let outcome = outcome { return try outcome.get() }
    throw failure ?? CocoaError(.fileReadUnknown)
  }

  // MARK: Replies

  private static let badCall = FlutterError(code: "ARG", message: "Missing argument", details: nil)

  private func run(_ result: @escaping FlutterResult, _ body: @escaping () throws -> Any?) {
    queue.async {
      let reply: Any?
      do {
        reply = try body()
      } catch {
        let e = error as NSError
        let missing = e.domain == NSCocoaErrorDomain
          && [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(e.code)
        let denied = e.domain == NSCocoaErrorDomain
          && [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(e.code)
        reply = FlutterError(
          code: missing ? "MISSING" : denied ? "DENIED" : "FILE",
          message: e.localizedDescription,
          details: nil
        )
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}

/// AES-GCM with the processor's own instructions. The app compares it with its own before using it.
enum SystemCipher {
  static func run(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    func data(_ name: String) -> Data? {
      ((call.arguments as? [String: Any])?[name] as? FlutterStandardTypedData)?.data
    }
    guard let bytes = data("bytes"), let key = data("key"), let nonce = data("nonce"), let aad = data("aad") else {
      return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
    }
    let isSealing = call.method == "aesSeal"
    DispatchQueue.global(qos: .userInitiated).async {
      let reply: Any?
      do {
        let secret = SymmetricKey(data: key)
        let number = try AES.GCM.Nonce(data: nonce)
        if isSealing {
          let box = try AES.GCM.seal(bytes, using: secret, nonce: number, authenticating: aad)
          reply = FlutterStandardTypedData(bytes: box.ciphertext + box.tag)
        } else {
          let box = try AES.GCM.SealedBox(nonce: number, ciphertext: bytes.dropLast(16), tag: bytes.suffix(16))
          reply = FlutterStandardTypedData(bytes: try AES.GCM.open(box, using: secret, authenticating: aad))
        }
      } catch {
        reply = FlutterError(code: "AES", message: error.localizedDescription, details: nil)
      }
      DispatchQueue.main.async { result(reply) }
    }
  }
}

/// Receipt printers with Bluetooth Low Energy, the only Bluetooth that an app on an iPhone may use
/// freely. They get the bytes as they are.
final class BluetoothPrinters: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  static let shared = BluetoothPrinters()

  /// Where receipt printers take their bytes. Another writable place is used only when none is there.
  private static let known = ["18F0", "FF00", "FFE0", "49535343-FE7D-4AE5-8FA9-9FAFD205E455", "E7810A71-73AE-499D-8C15-FAA9AEF0C3F2"]
    .map { CBUUID(string: $0) }

  private var central: CBCentralManager?
  private var whenReady: (() -> Void)?
  private var result: FlutterResult?
  private var found: [UUID: String] = [:]
  private var printer: CBPeripheral?
  private var bytes = Data()
  private var sent = 0
  private var place: CBCharacteristic?
  private var servicesLeft = 0
  private var limit: DispatchWorkItem?

  func find(_ result: @escaping FlutterResult) {
    start(result, seconds: 5, atEnd: { [weak self] in
      guard let self = self else { return }
      self.finish(self.found.sorted { $0.value < $1.value }
        .map { ["id": $0.key.uuidString, "name": $0.value, "link": "bluetooth"] })
    }) { [weak self] in
      self?.found = [:]
      self?.central?.scanForPeripherals(withServices: nil)
    }
  }

  func print(_ id: String, _ bytes: Data, _ result: @escaping FlutterResult) {
    // A long bill takes a while; a printer that is off should not.
    start(result, seconds: 15 + Double(bytes.count) / 2000, atEnd: { [weak self] in
      self?.fail("The printer does not answer. Is it on and near?")
    }) { [weak self] in
      guard let self = self else { return }
      guard let uuid = UUID(uuidString: id),
            let printer = self.central?.retrievePeripherals(withIdentifiers: [uuid]).first else {
        return self.fail("The printer was not found. Choose it again.")
      }
      self.bytes = bytes
      self.sent = 0
      self.place = nil
      self.printer = printer
      printer.delegate = self
      self.central?.connect(printer)
    }
  }

  private func start(_ result: @escaping FlutterResult, seconds: Double, atEnd: @escaping () -> Void, _ body: @escaping () -> Void) {
    guard self.result == nil else {
      return result(FlutterError(code: "PRINTER", message: "The printer is busy.", details: nil))
    }
    self.result = result
    let limit = DispatchWorkItem(block: atEnd)
    self.limit = limit
    whenReady = { [weak self] in
      self?.whenReady = nil
      DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: limit)
      body()
    }
    if let central = central {
      centralManagerDidUpdateState(central)
    } else {
      // This is what asks the person for permission, so not before a printer is wanted.
      central = CBCentralManager(delegate: self, queue: .main)
    }
  }

  private func finish(_ value: Any?) {
    limit?.cancel()
    whenReady = nil
    central?.stopScan()
    if let printer = printer { central?.cancelPeripheralConnection(printer) }
    printer = nil
    bytes = Data()
    let reply = result
    result = nil
    reply?(value)
  }

  private func fail(_ message: String) {
    finish(FlutterError(code: "PRINTER", message: message, details: nil))
  }

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard result != nil else { return }
    switch central.state {
    case .poweredOn: whenReady?()
    case .poweredOff: fail("Bluetooth is off. Turn it on and try again.")
    case .unauthorized: fail("The app may not use Bluetooth. Allow it in the settings of the phone.")
    case .unsupported: fail("This device has no Bluetooth.")
    default: break
    }
  }

  func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
    let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
    if let name = name, !name.isEmpty { found[peripheral.identifier] = name }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    peripheral.discoverServices(nil)
  }

  func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
    fail("The printer does not answer. Is it on and near?")
  }

  func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
    if peripheral == printer { fail("The printer stopped before the slip was done.") }
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    let services = peripheral.services ?? []
    servicesLeft = services.count
    if services.isEmpty { return fail("This device is not a receipt printer.") }
    services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
  }

  func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
    guard peripheral == printer else { return }
    servicesLeft -= 1
    guard servicesLeft == 0 else { return }
    let services = peripheral.services ?? []
    let sorted = services.filter { Self.known.contains($0.uuid) } + services.filter { !Self.known.contains($0.uuid) }
    place = sorted.flatMap { $0.characteristics ?? [] }
      .first { $0.properties.contains(.writeWithoutResponse) || $0.properties.contains(.write) }
    place == nil ? fail("This device is not a receipt printer.") : sendMore()
  }

  private func sendMore() {
    guard let printer = printer, let place = place else { return }
    if sent >= bytes.count {
      // Leaving at once would cut off what the printer has not taken yet.
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.finish(nil) }
      self.place = nil
      return
    }
    let type: CBCharacteristicWriteType = place.properties.contains(.write) ? .withResponse : .withoutResponse
    // At most 180 bytes: some printers say that they take more, and then drop it.
    let size = max(20, min(180, printer.maximumWriteValueLength(for: type)))
    func sendPart() {
      let end = min(sent + size, bytes.count)
      printer.writeValue(bytes.subdata(in: sent..<end), for: place, type: type)
      sent = end
    }
    if type == .withResponse {
      sendPart()
    } else {
      while sent < bytes.count, printer.canSendWriteWithoutResponse { sendPart() }
      if sent >= bytes.count { sendMore() }
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
    error == nil ? sendMore() : fail("The printer stopped before the slip was done.")
  }

  func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
    sendMore()
  }
}
