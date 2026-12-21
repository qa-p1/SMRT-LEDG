import AVFoundation
import Cocoa
import FlutterMacOS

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
      self.player?.stop()
      self.player = nil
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
