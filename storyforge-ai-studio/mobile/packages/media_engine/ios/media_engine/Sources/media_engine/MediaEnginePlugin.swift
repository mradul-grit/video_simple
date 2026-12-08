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
  func detectFace(uri: String, samples: Int64) async throws -> FaceInfo { throw notImplemented() }
  func analyzeReference(uri: String, taskId: String) async throws -> StyleMeasurement { throw notImplemented() }
  func createPreview(width: Int64, height: Int64) async throws -> Int64 { throw notImplemented() }
  func setPlan(planJson: String, keepPosition: Bool) async throws { throw notImplemented() }
  func play() throws { throw notImplemented() }
  func pause() throws { throw notImplemented() }
  func seekTo(outputMs: Int64) throws { throw notImplemented() }
  func disposePreview() throws {}
  func exportPlan(planJson: String, outPath: String, taskId: String) async throws -> String { throw notImplemented() }
  func saveToGallery(path: String, displayName: String) async throws -> String { throw notImplemented() }
  func shareVideo(uri: String, title: String) throws { throw notImplemented() }
  func canShareToReels() throws -> Bool { false }
  func shareToReels(uri: String, appId: String) throws { throw notImplemented() }
}
