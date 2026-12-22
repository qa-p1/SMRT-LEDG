import AVFoundation
import Cocoa
import FlutterMacOS
import Vision

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    VoicePlayer.shared.attach(to: flutterViewController.engine.binaryMessenger)

    super.awakeFromNib()
  }
}

/// Plays voice notes from memory, so that no copy is written to the disk.
final class VoicePlayer: NSObject, AVAudioPlayerDelegate {
  static let shared = VoicePlayer()

  private var channel: FlutterMethodChannel?
  private var player: AVAudioPlayer?

  func attach(to messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "com.smrtledger/phone_tools", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { return }
      if call.method != "readText" {
        self.player?.stop()
        self.player = nil
      }
      switch call.method {
      case "playAudio":
        guard let bytes = (call.arguments as? [String: Any])?["bytes"] as? FlutterStandardTypedData else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        do {
          let player = try AVAudioPlayer(data: bytes.data, fileTypeHint: "public.aac-audio")
          player.delegate = self
          self.player = player
          player.play()
          result(nil)
        } catch {
          result(FlutterError(code: "AUDIO", message: error.localizedDescription, details: nil))
        }
      case "readText":
        guard let bytes = (call.arguments as? [String: Any])?["bytes"] as? FlutterStandardTypedData else {
          return result(FlutterError(code: "ARG", message: "Missing argument", details: nil))
        }
        PhotoText.read(bytes.data, result)
      case "stopAudio":
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    self.player = nil
    channel?.invokeMethod("audioFinished", arguments: nil)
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
