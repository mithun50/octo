import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 380, height: 640)
    self.title = "Octo"

    RegisterGeneratedPlugins(registry: flutterViewController)
    registerFilesChannel(flutterViewController)

    super.awakeFromNib()
  }

  /// "pickText" opens the system file picker and answers {name, text}, or nil when the user
  /// backs out. Used to import playlist CSV files; the Android side is in MainActivity.kt.
  private func registerFilesChannel(_ controller: FlutterViewController) {
    let channel = FlutterMethodChannel(name: "octo/files", binaryMessenger: controller.engine.binaryMessenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "pickText" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let panel = NSOpenPanel()
      panel.canChooseFiles = true
      panel.canChooseDirectories = false
      panel.allowsMultipleSelection = false
      panel.allowedFileTypes = ["csv", "txt"]
      panel.begin { response in
        guard response == .OK, let url = panel.url else {
          result(nil)
          return
        }
        do {
          let data = try Data(contentsOf: url)
          if data.count > 8 * 1024 * 1024 {
            result(FlutterError(code: "read", message: "That file is too large", details: nil))
            return
          }
          let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
          result(["name": url.lastPathComponent, "text": text])
        } catch {
          result(FlutterError(code: "read", message: "Couldn't read that file", details: nil))
        }
      }
    }
  }
}
