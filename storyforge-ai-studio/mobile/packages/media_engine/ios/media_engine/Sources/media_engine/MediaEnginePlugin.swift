import Flutter
import UIKit

/// iOS is not built yet (AVFoundation port comes after the Android launch). Every call fails clearly.
public class MediaEnginePlugin: NSObject, FlutterPlugin, MediaEngineHostApi {
  public static func register(with registrar: FlutterPluginRegistrar) {
    MediaEngineHostApiSetup.setUp(binaryMessenger: registrar.messenger(), api: MediaEnginePlugin())
  }

  private func notImplemented() -> PigeonError {
    PigeonError(code: "NOT_IMPLEMENTED", message: "The media engine is not available on iOS yet.", details: nil)
  }

  func probe(uri: String) async throws -> ClipInfo { throw notImplemented() }
  func takePersistablePermission(uri: String) throws -> Bool { throw notImplemented() }
  func extractAudio(uri: String, outPath: String, taskId: String) async throws -> String { throw notImplemented() }
  func thumbnails(uri: String, count: Int64, maxSize: Int64, outDir: String) async throws -> [String] {
    throw notImplemented()
  }
  func cancel(taskId: String) throws {}
}
