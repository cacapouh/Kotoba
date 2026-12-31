import Foundation
import CoreML
@main struct Recognize {
 static func main() async {
  do {
   let model = try await HaasTranscriber.load(directory: URL(fileURLWithPath: ".model"), computeUnits: .cpuOnly)
   let stream = try model.makeStreamSession(mode: "verbatim")
   let audio = try loadAudio(url: URL(fileURLWithPath: ".test.wav"))
   for i in stride(from: 0, to: audio.count, by: 3200) {
    try stream.push(Array(audio[i..<min(i+3200,audio.count)]))
    while stream.ready { _ = try await stream.step(); print(stream.text) }
   }
   let result = try await stream.flush()
   print(result)
   if !result.contains("音声") { exit(1) }
  } catch { print(error); exit(1) }
 }
}
